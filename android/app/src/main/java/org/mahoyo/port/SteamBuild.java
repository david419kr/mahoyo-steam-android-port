package org.mahoyo.port;

import android.content.Context;
import org.json.*;
import java.io.*;
import java.util.*;

/** Steam 1.2 uses the same scripts as 1.1. Only changed archives need staging. */
final class SteamBuild {
    static final int BUILD=27223256;
    static final String EXE_SHA="59ba31018c67aa022e78b6e42ab131440bed65f46e1eee645fe159d9b3694482";
    static JSONObject profile(Context context)throws Exception{
        return SteamResources.assetJson(context,"steam-profile/steam12-source-profile.json",1024*1024);
    }
    final File source,base;
    final JSONArray archives;
    final Set<String> download=new LinkedHashSet<>();
    final long bytes;
    SteamBuild(File source,File base,JSONArray archives)throws Exception{
        this.source=source;this.base=base;this.archives=archives;
        long total=5970504L; // Steam 1.2 WoH.exe
        download.add("WoH.exe");
        for(int i=0;i<archives.length();i++){
            JSONObject row=archives.getJSONObject(i);
            if(base==null||row.optBoolean("updated")){
                download.add(row.getString("name"));
                total+=row.getLong("bytes");
            }
        }
        bytes=total;
    }
    static SteamBuild staging(Context context,File source)throws Exception{
        Installation install=new Installation(context);JSONObject record=install.read();
        File base=null;
        if(!"official".equals(record.optString("edition"))&&install.dataAvailable()){
            JSONObject marker=SteamResources.marker(install.dataRoot(record));
            File active=new File(marker.getString("source")).getCanonicalFile();
            if(active.getName().matches("steam-download-[a-f0-9-]{36}")&&install.child(active.getName()).equals(active)&&!active.equals(source))base=active;
        }
        return new SteamBuild(source,base,profile(context).getJSONArray("archives"));
    }
    static SteamBuild installed(Context context,JSONObject marker)throws Exception{
        File base=marker.has("base")?new Installation(context).child(marker.getString("base")):null;
        return new SteamBuild(new File(marker.getString("source")),base,profile(context).getJSONArray("archives"));
    }
    File archive(String name){return new File(download.contains(name)?source:base,name);}
    LinkedHashMap<String,HfaIndex.Entry> entries()throws Exception{
        LinkedHashMap<String,HfaIndex.Entry> result=new LinkedHashMap<>();
        for(int i=0;i<archives.length();i++)result.putAll(HfaIndex.read(archive(archives.getJSONObject(i).getString("name"))));
        return result;
    }
    File metadataExe(){return new File(base==null?new File(source,"compat"):base,"WoH.exe");}
    boolean available()throws Exception{
        for(int i=0;i<archives.length();i++){
            JSONObject row=archives.getJSONObject(i);File file=archive(row.getString("name"));
            if(!file.isFile()||file.length()!=row.getLong("bytes"))return false;
        }
        return true;
    }
}
