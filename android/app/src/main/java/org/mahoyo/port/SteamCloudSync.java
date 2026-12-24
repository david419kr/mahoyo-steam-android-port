package org.mahoyo.port;

import android.app.Activity;
import android.content.*;
import android.net.*;
import android.os.*;
import android.widget.Toast;
import org.json.JSONObject;
import java.io.*;
import java.nio.file.Files;
import java.util.*;
import java.util.concurrent.*;
import static org.mahoyo.port.SteamCloudPlan.Action.*;

/** Sync only manual slots and known shared progress. No network activity before opt-in. */
final class SteamCloudSync {
    private static final ExecutorService worker=Executors.newSingleThreadExecutor();
    private static final Handler main=new Handler(Looper.getMainLooper());
    private static final String GDB="Witch.gdb";
    private static final int N=SaveArchive.COUNT+1;
    private static volatile int generation;
    private static Future<?> pending;

    static void disable(Context context){
        generation++;
        if(pending!=null)pending.cancel(true);
        SteamCloudAuth.clear(context);
    }
    static void saved(MainActivity owner){
        request(owner,false);
    }
    static void request(Activity activity,boolean interactive){
        if(!(activity instanceof MainActivity)||activity.isDestroyed()||activity.isFinishing()||!SteamCloudUi.enabled(activity))return;
        MainActivity owner=(MainActivity)activity;
        if(!SteamCloudAuth.hasLogin(owner)){
            if(interactive)SteamCloudAuth.login(owner);
            else notice(owner,"cloud_auth_required");
            return;
        }
        if(!owner.startCloudCheck(interactive))return;
        SteamCloudSync job=new SteamCloudSync(owner,interactive);
        // Balance the UI even if a queued check is cancelled before its worker starts.
        FutureTask<Void> task=new FutureTask<Void>(job::run,null){
            @Override protected void done(){main.post(owner::finishCloudSync);}
        };
        pending=task;
        worker.execute(task);
    }
    private static void notice(MainActivity owner,String key,Object... values){
        main.post(()->{if(!owner.isDestroyed()&&!owner.isFinishing()&&SteamCloudUi.enabled(owner))
            Toast.makeText(owner,String.format(Locale.getDefault(),UiText.key(owner,key),values),
                    key.equals("cloud_auto_start")?Toast.LENGTH_SHORT:Toast.LENGTH_LONG).show();});
    }

    private final MainActivity owner;
    private final boolean manual;
    private final int ticket=generation;
    private final Map<String,byte[]> outgoing=new LinkedHashMap<>();
    private int imports,exports;
    private boolean skipped,progressChanged;
    private String phase="login";
    private SteamCloudSync(MainActivity activity,boolean manual){owner=activity;this.manual=manual;}
    private void active()throws InterruptedException{
        if(ticket!=generation||Thread.currentThread().isInterrupted()||!SteamCloudUi.enabled(owner))
            throw new InterruptedException();
    }
    private void run(){
        try{
            active();
            if(!manual)notice(owner,"cloud_auto_start");
            ConnectivityManager cm=owner.getSystemService(ConnectivityManager.class);
            NetworkCapabilities caps=cm.getNetworkCapabilities(cm.getActiveNetwork());
            if(caps==null||!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)){
                notice(owner,"cloud_offline");
                return;
            }
            try(SteamCloudAuth.Connection login=SteamCloudAuth.connect(owner)){
                sync(login.getTransport(),owner.getSharedPreferences("cloud-slots-"+login.getAccount(),Context.MODE_PRIVATE));
            }
            android.util.Log.i("WoH.Cloud","Sync complete: imported="+imports+" exported="+exports+
                    " progressUpload="+outgoing.containsKey(GDB)+" skipped="+skipped);
            if(skipped)notice(owner,"cloud_partial");
            else if(imports>0||exports>0)notice(owner,"cloud_synced",imports,exports);
            else notice(owner,progressChanged?"cloud_progress_synced":"cloud_current");
        }catch(SteamCloudAuth.AccountMismatch mismatch){notice(owner,"cloud_account_mismatch");}
        catch(SteamCloudAuth.LoginRequired expired){
            if(manual)main.post(()->SteamCloudAuth.login(owner));
            else notice(owner,"cloud_auth_required");
        }catch(Exception failure){
            if(ticket==generation){
                // Do not log exception messages, URLs, account details or save contents.
                Throwable cause=failure;
                while(cause.getCause()!=null&&cause.getCause()!=cause)cause=cause.getCause();
                String location="";
                for(StackTraceElement frame:cause.getStackTrace())
                    if(frame.getClassName().startsWith("org.mahoyo.port.")){location=frame.getFileName()+":"+frame.getLineNumber();break;}
                android.util.Log.w("WoH.Cloud","Sync deferred during "+phase+": "+cause.getClass().getSimpleName()+" "+location);
                notice(owner,"cloud_failed");
            }
        }
    }
    private static String save(int i){return "saves/slot"+i+".whs";}
    private static String thumb(int i){return "thumbnails/slot"+i+".thumb";}
    // Rejoin previously exported slots after reinstall or an interrupted upload.
    // Do not equate two independent saves just because the dialogue is the same.
    private static void matchCopies(SaveArchive.Archive before,Map<String,byte[]> incoming,
                                    int[] pairing,String[] local,String[] remote,
                                    String[] priorLocal,String[] priorCloud,SharedPreferences.Editor receipts)throws Exception{
        for(int j=1;j<N;j++){
            if(priorLocal[j]!=null||priorCloud[j]!=null)continue;
            byte[] bytes=incoming.get(SteamSlot.name(pairing[j]));
            if(bytes==null)continue;
            SteamSlot pc;
            try{pc=SteamSlot.parse(bytes);}catch(IOException bad){continue;}
            for(int i:before.slots()){
                if(priorLocal[i]!=null||priorCloud[i]!=null||before.times.get(save(i))!=pc.time)continue;
                try{if(!pc.matches(Files.readAllBytes(before.files.get(save(i)).toPath()),pc.time))continue;}
                catch(IOException different){continue;}
                int swap=pairing[j];pairing[j]=pairing[i];pairing[i]=swap;
                priorLocal[i]=local[i];priorCloud[i]=remote[swap];
                receipts.putInt("pair"+j,pairing[j]).putInt("pair"+i,swap)
                        .putString("local"+i,local[i]).putString("cloud"+i,remote[swap]);
                break;
            }
        }
    }

    private void sync(SteamCloudTransport cloud, SharedPreferences state)throws Exception{
        phase="listing";
        SteamCloudTransport.Snapshot snapshot=cloud.list();
        File external=owner.getExternalFilesDir(null);
        if(external==null)throw new IOException("Storage unavailable");
        File saves=new File(external,"savedata"),thumbs=new File(owner.getFilesDir(),"slot-thumbnails");
        File journal=new File(owner.getFilesDir(),"save-transfer");
        File backup=new File(owner.getFilesDir(),"steam-cloud-backups");
        String[] remote=new String[N],local=new String[N],priorLocal=new String[N],priorCloud=new String[N];
        int[] pairing=new int[N];
        for(int i=1;i<N;i++){
            pairing[i]=state.getInt("pair"+i,i);
            priorLocal[i]=state.getString("local"+i,null);
            priorCloud[i]=state.getString("cloud"+i,null);
            SteamCloudTransport.Entry entry=snapshot.getFiles().get(SteamSlot.name(i));
            if(entry!=null)remote[i]=entry.getSha1();
        }
        // Fetch only changed slots. Keep network waits outside the game pause.
        phase="download";
        Map<String,byte[]> incoming=new HashMap<>();
        for(int i=1;i<N;i++){
            int j=pairing[i];
            if(remote[j]!=null&&!remote[j].equals(priorCloud[i])){
                active();
                String name=SteamSlot.name(j);
                incoming.put(name,cloud.download(snapshot,name));
            }
        }
        if(snapshot.getFiles().containsKey(GDB))incoming.put(GDB,cloud.download(snapshot,GDB));
        cloud.verify(snapshot);active();
        // Check without pausing playback or taking over either window. Re-read under
        // the normal save lock below before applying anything, since play can continue.
        phase="comparison";
        try(SaveArchive.Archive current=SaveSyncMerge.snapshot(saves,thumbs,owner.getCacheDir())){
            String[] hashes=new String[N];
            for(int i:current.slots())hashes[i]=SaveArchive.hash(current.files.get(save(i)));
            int[] pairs=pairing.clone();
            String[] lastLocal=priorLocal.clone(),lastCloud=priorCloud.clone();
            SharedPreferences.Editor matches=state.edit();
            matchCopies(current,incoming,pairs,hashes,remote,lastLocal,lastCloud,matches);
            SteamCloudPlan check=new SteamCloudPlan(pairs,hashes,remote,lastLocal,lastCloud);
            if(!check.hasTransfers()&&(!incoming.containsKey(GDB)||progressEdits(current,incoming.get(GDB)).isEmpty())){
                active();
                if(!Arrays.equals(lastLocal,priorLocal)&&!matches.commit())throw new IOException("Cannot save Cloud pairing");
                for(int i=1;i<N;i++)if(check.actions[i]==CONFLICT){
                    skipped=true;
                    notice(owner,"cloud_conflict",i);
                }
                return;
            }
        }
        active();
        phase="conversion";
        owner.beginSaveSync(true);
        try(SaveArchive.Archive updates=new SaveArchive.Archive(owner.getCacheDir())){
            SaveArchive.recover(saves,thumbs,journal);
            try(SaveArchive.Archive before=SaveSyncMerge.snapshot(saves,thumbs,owner.getCacheDir())){
                for(int i:before.slots())local[i]=SaveArchive.hash(before.files.get(save(i)));
                SharedPreferences.Editor receipts=state.edit();
                matchCopies(before,incoming,pairing,local,remote,priorLocal,priorCloud,receipts);
                SteamCloudPlan plan=new SteamCloudPlan(pairing,local,remote,priorLocal,priorCloud);
                for(int i=1;i<N;i++){
                    active();
                    int target=plan.remote[i];
                    String name=SteamSlot.name(target);
                    if(pairing[i]!=target){
                        receipts.putInt("pair"+i,target).remove("local"+i).remove("cloud"+i);
                        priorLocal[i]=priorCloud[i]=null;
                    }
                    if(plan.actions[i]==CONFLICT){skipped=true;notice(owner,"cloud_conflict",i);continue;}
                    if(plan.actions[i]==NONE)continue;
                    try{
                        if(plan.actions[i]==PULL){
                            stage(owner,saves,updates,i,incoming.get(name));
                            receipts.putString("local"+i,SaveArchive.hash(updates.files.get(save(i))))
                                    .putString("cloud"+i,remote[target]);
                            imports++;
                        }else{
                            byte[] bytes=export(owner,before,i);
                            outgoing.put(name,bytes);exports++;
                        }
                    }catch(IOException unsupported){
                        skipped=true;
                        android.util.Log.w("WoH.Cloud","Skipped slot "+i+" ("+plan.actions[i]+")");
                        notice(owner,"cloud_unsupported",i);
                    }
                }
                phase="progress";
                if(incoming.containsKey(GDB))progress(before,updates,incoming.get(GDB));
                phase="local save";
                active();
                SaveArchive.Plan localPlan=SaveArchive.exactPlan(updates,saves,thumbs);
                if(!localPlan.replacements.isEmpty()){
                    if(!before.files.isEmpty()){
                        backup.mkdirs();
                        SaveArchive.write(before,new FileOutputStream(new File(backup,"previous-android.zip")),"cloud-1");
                    }
                    SaveArchive.apply(localPlan,journal,true,owner::importSaveSyncProgress);
                }
                // Persist the mapping before upload. A partial transfer then retries
                // the same destinations instead of allocating further slots.
                if(!receipts.commit())throw new IOException("Cannot save Cloud pairing");
                pairing=plan.remote;
            }
        }finally{owner.endSaveSync();}
        if(outgoing.isEmpty())return;
        for(String name:outgoing.keySet()){
            if(snapshot.getFiles().containsKey(name)){
                active();
                byte[] old=incoming.get(name);
                if(old==null)old=cloud.download(snapshot,name);
                backup.mkdirs();
                Files.write(new File(backup,name).toPath(),old);
            }
        }
        active();
        phase="upload";
        SteamCloudTransport.Snapshot result=cloud.upload(snapshot,outgoing);
        SharedPreferences.Editor receipts=state.edit();
        for(int i=1;i<N;i++){
            String name=SteamSlot.name(pairing[i]);
            if(outgoing.containsKey(name))receipts.putString("local"+i,local[i]).putString("cloud"+i,result.getFiles().get(name).getSha1());
        }
        if(!receipts.commit())throw new IOException("Cannot save Cloud revision");
    }

    private static void stage(MainActivity owner,File saves,SaveArchive.Archive updates,int slot,byte[] data)throws Exception {
        if(data==null)throw new IOException("Missing Steam slot");
        SteamSlot position=SteamSlot.parse(data);
        String leaf=UUID.randomUUID()+".whs";
        File temp=new File(saves,"steam-import-"+leaf);
        try{
            JSONObject result=owner.cloudCommand("steamImport",position.replay(leaf));
            if(!result.optBoolean("ok")||result.optInt("modulePc")!=position.pc||
                    result.optInt("section",-1)!=position.section||result.optInt("textId",-2)!=position.textId||
                    result.optInt("page",Integer.MIN_VALUE)!=position.page)
                throw new IOException("Unsupported Steam checkpoint");
            File save=new File(updates.root,"slot"+slot+".whs"),thumb=new File(updates.root,"slot"+slot+".thumb");
            Files.copy(temp.toPath(),save.toPath());
            if(!save.setLastModified(position.time))throw new IOException("Cannot timestamp save");
            SteamCloudThumbnail.sidecar(data,SlotSaveMetadata.read(save),thumb);
            updates.files.put(save(slot),save);updates.files.put(thumb(slot),thumb);
        }finally{temp.delete();}
    }
    private static byte[] export(MainActivity owner,SaveArchive.Archive before,int slot)throws Exception{
        JSONObject result=owner.cloudCommand("steamInspect",Integer.toString(slot));
        if(!result.optBoolean("ok"))throw new IOException("Unsupported Android checkpoint");
        File source=before.files.get(save(slot));
        SteamSlot position=new SteamSlot(result.getString("module"),result.getInt("modulePc"),result.getInt("textId"),
                result.getInt("section"),result.getInt("page"),source.lastModified());
        return position.export(Files.readAllBytes(source.toPath()),SteamCloudThumbnail.pixels(before.files.get(thumb(slot))));
    }
    private static Map<String,byte[]> progressEdits(SaveArchive.Archive before,byte[] gdb)throws Exception{
        Map<String,byte[]> current=new HashMap<>();
        for(String name:SaveCommon.NAMES){
            File f=before.files.get("saves/"+name);
            if(f!=null)current.put(name,Files.readAllBytes(f.toPath()));
        }
        return SteamCloudProgress.merge(SteamSaveCodec.unpack(gdb),current);
    }
    private void progress(SaveArchive.Archive before,SaveArchive.Archive updates,byte[] gdb)throws Exception{
        for(Map.Entry<String,byte[]> edit:progressEdits(before,gdb).entrySet()){
            progressChanged=true;
            String name=edit.getKey();
            if(GDB.equals(name)){
                byte[] bytes=SteamSaveCodec.pack(edit.getValue());
                if(!Arrays.equals(edit.getValue(),SteamSaveCodec.unpack(bytes)))throw new IOException("Progress conversion failed");
                outgoing.put(name,bytes);
            }else{
                SaveCommon.validate(name,edit.getValue());
                File file=new File(updates.root,name);Files.write(file.toPath(),edit.getValue());
                updates.files.put("saves/"+name,file);
            }
        }
    }
}
