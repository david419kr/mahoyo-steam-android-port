package org.mahoyo.port;

import org.junit.Test;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.*;
import static org.junit.Assert.*;

public class SteamCloudProgressTest {
    private static final int NUM = 128 + 8, FLAGS = NUM + 1028, IMAGES = FLAGS + 260;
    private static ByteBuffer le(byte[] bytes) { return ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN); }
    private static byte[] steam() {
        ByteBuffer b = le(new byte[IMAGES + 16 + 364]);
        b.put("WitchProject_03\0".getBytes(StandardCharsets.US_ASCII));
        b.position(40);
        b.putInt(8).putInt(NUM-128).putInt(1028).putInt(FLAGS-128).putInt(260)
                .putInt(IMAGES-128).putInt(16).putInt(IMAGES+16-128);
        b.putInt(128, 123456);
        b.putInt(NUM, 256).putInt(NUM+4+8*4, 13).putInt(NUM+4+26*4, (1<<1)|(1<<6));
        b.putInt(FLAGS, 2048).put(FLAGS+4+128/8, (byte)1).put(FLAGS+4+500/8,(byte)16);
        b.position(IMAGES);
        b.putInt(1).put("img0001.mzp\0".getBytes(StandardCharsets.US_ASCII));
        b.putInt(759);
        return b.array();
    }

    @Test public void unionsUnlocksAndImagesWithoutReplacingSettingsOrUnknownState() throws Exception {
        int[] vars = new int[4096]; vars[8]=212; vars[26]=(1<<9)|(1<<5);
        byte[] flags = new byte[16384]; flags[206]=1; flags[290]=1; flags[600]=1;
        Map<String,byte[]> local = new HashMap<>();
        local.put("shared.whp",SaveCommonTest.shared(4,vars,flags));
        local.put("seen-images.whp", SaveCommonTest.text("WOHSEEN1\n\"img0002.mzp\"\n\"img_unused.mzp\"\n"));
        byte[] pc = steam();
        Map<String,byte[]> result = SteamCloudProgress.merge(pc,local);
        assertArrayEquals(steam(),pc);
        SaveCommon.Shared shared = new SaveCommon.Shared(SaveCommon.payload(result.get("shared.whp")));
        assertEquals(5,shared.generation); assertEquals(212,shared.variables[8]);
        assertEquals((1<<9)|(1<<1)|(1<<5),shared.variables[26]);
        assertEquals(1,shared.flags[128]); assertEquals(1,shared.flags[600]); assertEquals(0,shared.flags[500]);
        assertEquals("WOHSEEN1\n\"img0001.mzp\"\n\"img0002.mzp\"\n\"img_unused.mzp\"\n",
                new String(SaveCommon.payload(result.get("seen-images.whp")), StandardCharsets.UTF_8));
        ByteBuffer out = le(result.get("Witch.gdb"));
        assertEquals(13,out.getInt(NUM+4+8*4)); assertEquals(123456,out.getInt(128));
        assertEquals((1<<9)|(1<<1)|(1<<6),out.getInt(NUM+4+26*4));
        assertEquals(64,out.get(FLAGS+4+206/8)); assertEquals(4,out.get(FLAGS+4+290/8));
        assertEquals(0,out.get(FLAGS+4+600/8)); assertEquals(16,out.get(FLAGS+4+500/8));
        assertEquals(2,out.getInt(IMAGES)); assertEquals(28,out.getInt(64));
        assertEquals(759,out.getInt(128+out.getInt(68)));
        assertTrue(SteamCloudProgress.merge(out.array(),result).isEmpty());
    }

    @Test public void noFabricatedDatabaseAndNoPartialMergeOnCorruption() throws Exception {
        assertTrue(SteamCloudProgress.merge(null,Collections.emptyMap()).isEmpty());
        for (int offset : new int[]{0,36,44,52,56,60,64,68,NUM,FLAGS,IMAGES,IMAGES+15}) {
            byte[] input = steam(); input[offset] ^= 1;
            try { SteamCloudProgress.merge(input,Collections.emptyMap()); fail("Invalid offset "+offset); }
            catch (IOException expected) {}
        }
        Map<String,byte[]> fresh = SteamCloudProgress.merge(steam(),Collections.emptyMap());
        assertFalse(fresh.containsKey("Witch.gdb"));
        assertTrue(SteamCloudProgress.merge(steam(),fresh).isEmpty());
    }
}
