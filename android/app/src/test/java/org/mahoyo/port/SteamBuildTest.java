package org.mahoyo.port;

import org.json.*;
import org.junit.Test;
import java.io.File;
import java.nio.file.Files;
import java.util.*;
import static org.junit.Assert.*;

public class SteamBuildTest {
    private JSONObject profile(String version)throws Exception{
        return new JSONObject(new String(Files.readAllBytes(new File("../../data/steam"+version+"-source-profile.json").toPath()),java.nio.charset.StandardCharsets.UTF_8));
    }
    @Test public void upgradeOnlySharesIdenticalArchives()throws Exception{
        JSONArray old=profile("11").getJSONArray("archives"),next=profile("12").getJSONArray("archives");
        Map<String,String> hashes=new HashMap<>();
        for(int i=0;i<old.length();i++){
            JSONObject row=old.getJSONObject(i);
            hashes.put(row.getString("name"),row.getString("sha256"));
        }
        File current=new File("current"),base=new File("previous");
        SteamBuild update=new SteamBuild(current,base,next),fresh=new SteamBuild(current,null,next);
        assertEquals(next.length()+1,fresh.download.size());
        assertTrue(update.download.contains("WoH.exe"));
        assertEquals(new File(base,"WoH.exe"),update.metadataExe());
        assertEquals(new File(current,"compat/WoH.exe"),fresh.metadataExe());
        for(int i=0;i<next.length();i++){
            JSONObject row=next.getJSONObject(i);String name=row.getString("name");
            boolean same=row.getString("sha256").equals(hashes.get(name));
            assertEquals(name,!same,update.download.contains(name));
            assertEquals(new File(same?base:current,name),update.archive(name));
            assertEquals(new File(current,name),fresh.archive(name));
        }
    }
    @Test public void activatingOfficialPreservesPriorInstallUntilCommit()throws Exception{
        for(String edition:new String[]{"vanilla","korean"}){
            JSONObject owned=InstallationRecord.confirm(InstallationRecord.empty(),"76561198000000000");
            JSONObject previous=InstallationRecord.activate(owned,"old",edition);
            JSONObject next=InstallationRecord.activate(previous,"new","official");
            assertEquals("old",previous.getString("root"));
            assertEquals(edition,previous.getString("edition"));
            assertTrue(InstallationRecord.ready(next));
            assertEquals("official",next.getString("edition"));
            assertEquals(previous.getString("steamId"),next.getString("steamId"));
        }
    }
}
