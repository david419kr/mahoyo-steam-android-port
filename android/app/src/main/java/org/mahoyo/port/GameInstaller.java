package org.mahoyo.port;
import android.content.Context;
import android.net.Uri;


import org.json.*;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.*;
import java.util.function.Consumer;

/** User-initiated import/verification. All destinations are app-owned, independent installations. */
final class GameInstaller {
 interface Progress {void update(String stage,long done,long total);}
 static final class Result {final File root;final String edition;Result(File r,String e){root=r;edition=e;}}
 private static void canceled()throws InterruptedIOException{if(Thread.currentThread().isInterrupted())throw new InterruptedIOException("Installation canceled");}
 static String digest(File file,Progress progress,long base,long total)throws Exception{
  MessageDigest digest=MessageDigest.getInstance("SHA-256");try(InputStream in=new FileInputStream(file)){byte[] buffer=new byte[1024*1024];int n;long done=0,reported=0;while((n=in.read(buffer))!=-1){canceled();digest.update(buffer,0,n);done+=n;if(done-reported>=16*1024*1024){reported=done;progress.update("verifying",base+done,total);}}}
  StringBuilder result=new StringBuilder();for(byte b:digest.digest())result.append(String.format(Locale.ROOT,"%02x",b&255));return result.toString();
 }
 static void verifySteam(Context context,File source,Progress progress)throws Exception{
  verifySteam(SteamBuild.staging(context,source),progress);
 }
 static void verifySteam(SteamBuild build,Progress progress)throws Exception{
  if(!build.available())throw new IOException("Incomplete Steam game archives");
  File exe=new File(build.source,"WoH.exe");
  if(!digest(exe,(s,d,t)->{},0,0).equals(SteamBuild.EXE_SHA)||!digest(build.metadataExe(),(s,d,t)->{},0,0).equals(SteamPe.SOURCE_SHA))throw new IOException("Unsupported Steam game version");
  JSONArray rows=build.archives;long total=0,done=0;
  for(int i=0;i<rows.length();i++)total+=rows.getJSONObject(i).getLong("bytes");
  for(int i=0;i<rows.length();i++){
   JSONObject row=rows.getJSONObject(i);File file=build.archive(row.getString("name"));
   if(!digest(file,progress,done,total).equals(row.getString("sha256")))throw new IOException("Unsupported or corrupt Steam file: "+file.getName());
   done+=file.length();progress.update("verifying",done,total);
  }
 }
 static Result steam(Context context,SteamBuild build,Progress progress)throws Exception{
  verifySteam(build,progress);Installation install=new Installation(context);File root=install.child("game-steam-"+UUID.randomUUID());
  try{
   SteamResources.prepare(context,build.source,root,null,message->progress.update("preparing",0,0),build);
   checkRuntime(root,"official");return new Result(root,"official");
  }catch(Exception e){removeGenerated(install,root);throw e;}
 }
 static Result patch(Context context,Uri uri,Progress progress)throws Exception{
  Installation install=new Installation(context);JSONObject active=install.read();
  if(active.optString("edition").equals("official")||!install.ready()||!active.getString("backend").equals("steam"))throw new IOException("Install the original Steam files before applying the Korean ZIP");
  File source=new SteamResources(context,install.dataRoot(active)).source();String id=UUID.randomUUID().toString();File patch=install.child("patch-"+id),root=install.child("game-steam-"+id);boolean complete=false;
  JSONObject profile=SteamResources.assetJson(context,"steam-profile/source-profile.json",1024*1024);JSONArray files=profile.getJSONObject("koreanPatch").getJSONArray("files");long bytes=0;for(int i=0;i<files.length();i++)bytes+=files.getJSONObject(i).getLong("bytes");
  if(!InstallSpace.enough(patch.getParentFile().getUsableSpace(),bytes,0,InstallSpace.STEAM_RESERVE))throw new IOException(context.getString(R.string.setup_storage));
  try{InputStream input=context.getContentResolver().openInputStream(uri);if(input==null)throw new IOException("Cannot read selected ZIP");KoreanPatch.unpack(input,patch,files,(d,t)->{canceled();progress.update("importing",d,t);});canceled();SteamResources.prepare(context,source,root,patch,message->{progress.update("preparing",0,0);});canceled();checkRuntime(root,"korean");complete=true;return new Result(root,"korean");}
  finally{if(!complete){removeGenerated(install,root);removeGenerated(install,patch);}}
 }
 // Retain the 1.1 metadata executable and unchanged archives. Only retire superseded
 // app-owned files after the new installation is committed and readable.
 static void retireLegacy(Installation install,JSONObject previous,File root,SteamBuild build){
  if(build==null||build.base==null||!previous.optBoolean("ready"))return;
  try{
   if(!root.equals(install.dataRoot(install.read()))||!install.dataAvailable())return;
   File old=install.dataRoot(previous);
   if(!old.getName().matches("game-steam-[a-f0-9-]{36}")||old.equals(root))return;
   JSONObject marker=SteamResources.marker(old);
   if(!build.base.equals(new File(marker.getString("source")).getCanonicalFile()))return;
   for(String name:build.download){
    if(!name.matches("data[0-9]{5}[.]hfa"))continue;
    File file=new File(build.base,name);
    if(file.isFile()&&file.getCanonicalFile().equals(file))Files.deleteIfExists(file.toPath());
   }
   if(marker.has("patch")){
    File patch=new File(marker.getString("patch"));
    if(patch.getName().equals("patch-"+old.getName().substring("game-steam-".length())))removeGenerated(install,patch);
   }
   removeGenerated(install,old);
  }catch(Exception ignored){/* Failure to reclaim storage must not roll back activation. */}
 }
 static void discard(Context context,Result result)throws Exception{
  Installation install=new Installation(context);JSONObject active=install.read();if(active.optString("root").equals(result.root.getName()))return;
  if(SteamResources.available(result.root)){JSONObject marker=new JSONObject(new String(Files.readAllBytes(new File(result.root,SteamResources.MARKER).toPath()),StandardCharsets.UTF_8));if(marker.has("patch"))removeGenerated(install,new File(marker.getString("patch")));}
  removeGenerated(install,result.root);
 }
 private static void removeGenerated(Installation install,File target)throws Exception{
  String name=target.getName();if(!name.matches("(?:game-steam-|patch-)[a-f0-9-]{36}")||!install.child(name).equals(target.getCanonicalFile()))throw new IOException("Refusing cleanup outside generated installation");
  if(!target.exists())return;try(java.util.stream.Stream<java.nio.file.Path> paths=Files.walk(target.toPath())){for(java.nio.file.Path path:(Iterable<java.nio.file.Path>)paths.sorted(Comparator.reverseOrder())::iterator)Files.deleteIfExists(path);}
 }
 static void checkRuntime(File root,String edition)throws Exception{long handle=NativeBridge.createConfigured(root.getPath(),edition,edition.equals("vanilla")?"en":"ko");try{JSONObject state=new JSONObject(NativeBridge.snapshot(handle));if(!state.optString("error").isEmpty())throw new IOException(state.optString("error"));}finally{NativeBridge.destroy(handle);}}
 private GameInstaller(){}
}
