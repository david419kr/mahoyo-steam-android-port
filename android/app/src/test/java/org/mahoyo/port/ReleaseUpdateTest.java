package org.mahoyo.port;

import java.io.IOException;
import org.json.*;
import org.junit.Test;
import static org.junit.Assert.*;

public class ReleaseUpdateTest {
    private static final String REPOSITORY="david419kr/mahoyo-steam-android-port";
    private JSONObject release(String tag)throws Exception {return release(REPOSITORY,tag);}
    private JSONObject release(String repository,String tag)throws Exception {
        String base="https://github.com/"+repository+"/releases/";
        JSONObject apk=new JSONObject().put("name","mahoyo-unofficial.apk").put("size",37000000)
            .put("digest","sha256:"+"a".repeat(64)).put("browser_download_url",base+"download/"+tag+"/mahoyo-unofficial.apk");
        return new JSONObject().put("tag_name",tag).put("draft",false).put("prerelease",false)
            .put("html_url",base+"tag/"+tag).put("assets",new JSONArray().put(apk));
    }
    private void rejects(JSONObject json)throws Exception {try{ReleaseUpdate.parse(json.toString());fail("Invalid release accepted");}catch(IOException expected){}}
    @Test public void numericVersionsAndStableAfterLocalTest()throws Exception {
        ReleaseUpdate update=ReleaseUpdate.parse(release("v0.6.12").toString());assertTrue(update.newerThan("0.6.9"));assertTrue(update.newerThan("0.6.11"));assertTrue(update.newerThan("0.6.12-test"));assertFalse(update.newerThan("0.6.12"));assertFalse(update.newerThan("0.7.0"));assertEquals("0.6.12",update.version);
        assertTrue(ReleaseUpdate.parse(release("v1.0.0").toString()).newerThan("0.99.999"));
    }
    @Test public void rejectsDraftsPrereleasesUnknownTagsAndMissingApk()throws Exception {
        rejects(release("v0.6.12").put("draft",true));rejects(release("v0.6.12").put("prerelease",true));rejects(release("v0.6.12-test"));rejects(release("v0.6"));rejects(release("latest"));rejects(release("../v0.6.12"));rejects(release("v0.6.12").put("assets",new JSONArray()));
    }
    @Test public void onlyTheExactRepositoryAndAssetMayBeDownloaded()throws Exception {
        for(String url:new String[]{"http://github.com/"+REPOSITORY+"/releases/download/v0.6.12/mahoyo-unofficial.apk","https://example.com/update.apk","https://github.com/other/repo/releases/download/v0.6.12/mahoyo-unofficial.apk","https://github.com/"+REPOSITORY+"/releases/download/v0.6.12/mahoyo-unofficial.apk?other=1"}){
            JSONObject row=release("v0.6.12");row.getJSONArray("assets").getJSONObject(0).put("browser_download_url",url);rejects(row);
        }
    }
    @Test public void repositoryRenameChangesBothLinksWithoutChangingApi()throws Exception {
        assertEquals("https://api.github.com/repositories/1428005540/releases/latest",ReleaseUpdate.API);
        String renamed="david419kr/mahoyo-steam-mobile-port";
        JSONObject row=release(renamed,"v0.7.1");
        row.getJSONArray("assets").put(new JSONObject().put("name","Mahoyo.ipa"));
        ReleaseUpdate update=ReleaseUpdate.parse(row.toString());
        assertEquals("https://github.com/"+renamed+"/releases/tag/v0.7.1",update.page);
        assertEquals("https://github.com/"+renamed+"/releases/download/v0.7.1/mahoyo-unofficial.apk",update.url);
        rejects(row.put("html_url","https://github.com/"+REPOSITORY+"/releases/tag/v0.7.1"));
    }
    @Test public void rejectsUntrustedOrMismatchedReleasePage()throws Exception {
        for(String base:new String[]{"http://github.com/owner/repo","https://github.com@other.com/owner/repo",
                "https://github.com/owner/..","https://github.com/owner/a%2Fb","https://github.com/owner/repo/extra"}){
            JSONObject row=release("v1.0.0").put("html_url",base+"/releases/tag/v1.0.0");
            row.getJSONArray("assets").getJSONObject(0).put("browser_download_url",base+"/releases/download/v1.0.0/mahoyo-unofficial.apk");
            rejects(row);
        }
        rejects(release("v1.0.0").put("html_url","https://github.com/"+REPOSITORY+"/releases/tag/v2.0.0"));
    }
    @Test public void validatesAssetSizeDigestAndDuplicates()throws Exception {
        for(long size:new long[]{0,-1,256L*1024*1024+1}){JSONObject row=release("v0.6.12");row.getJSONArray("assets").getJSONObject(0).put("size",size);rejects(row);}
        JSONObject row=release("v0.6.12");row.getJSONArray("assets").getJSONObject(0).put("digest","sha256:bad");rejects(row);
        row=release("v0.6.12");row.getJSONArray("assets").put(row.getJSONArray("assets").get(0));rejects(row);
        row=release("v0.6.12");row.getJSONArray("assets").getJSONObject(0).remove("digest");assertNotNull(ReleaseUpdate.parse(row.toString())); // Installed certificate is still mandatory.
    }
}
