package org.mahoyo.port;

import org.junit.Test;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.zip.CRC32;
import static org.junit.Assert.*;

public class SteamSceneTest {
    private static void text(ByteBuffer b, String s) {
        byte[] data = s.getBytes(StandardCharsets.US_ASCII);
        b.putInt(data.length).put(data);
    }

    private static byte[] save(String image) {
        ByteBuffer b = ByteBuffer.allocate(1024).order(ByteOrder.LITTLE_ENDIAN);
        b.put("WOHSAVE2".getBytes(StandardCharsets.US_ASCII)).putLong(0);
        b.putInt(0).putInt(1).putInt(1).putInt(2);
        text(b,image); text(b,"event"); text(b,"");
        b.putDouble(0).putDouble(0).putDouble(1920).putDouble(1080).putDouble(1).put(new byte[20]);
        b.putInt(1);
        text(b,"m01.hw"); text(b,"bgm");
        b.putInt(1).putDouble(.8).putInt(0).putInt(0).putLong(0);
        text(b,"WOHHOST23\n1\n1 0 0.5 0.5 1 1 \"" + image + "\" 0 0 0 0 0 0 0 0 0 0 0 1 0 0 0 0 0 0 -1 -960 -540 1 1 1\n"
                + "WINDOWFADE2 1 65536 0\nAUDIOPAN1 1\n\"bgm\" 64\n");
        CRC32 crc = new CRC32();
        crc.update(b.array(),16,b.position()-16);
        b.putInt(8,b.position()-16).putInt(12,(int)crc.getValue());
        return Arrays.copyOf(b.array(),b.position());
    }

    @Test public void keepsNativeOffsetsThroughInactiveJobsAndAudio() throws Exception {
        byte[] whs = save("test001.mzp");
        ByteBuffer pc = ByteBuffer.wrap(SteamScene.graphics(whs)).order(ByteOrder.LITTLE_ENDIAN);
        // Native checkpoint with one 11-character layer name and one 6-character BGM name.
        assertEquals(1031,pc.limit());
        assertEquals(64,pc.getInt(12));
        assertEquals(1,pc.get(17));
        assertEquals("test001.mzp",new String(pc.array(),19,11,StandardCharsets.US_ASCII));
        assertEquals(320,pc.getFloat(79),0);
        assertEquals(180,pc.getFloat(83),0);
        assertEquals(65536,pc.getInt(135));
        assertEquals(2,pc.getInt(139));
        assertEquals(2,pc.getInt(937));
        assertEquals("m01.hw",new String(pc.array(),942,6,StandardCharsets.US_ASCII));
        assertEquals(80,pc.getInt(950));
        assertEquals(64,pc.getInt(954));
        assertEquals(1,pc.getInt(958));
        assertEquals(20,pc.getInt(969));
        assertEquals(20,pc.getInt(993));
        assertEquals(1,pc.getInt(1017));
        assertEquals(1,pc.getInt(1022));
        assertArrayEquals(new byte[]{1,0,0,0,0,0},SteamScene.window(whs));
    }

    @Test public void rejectsCorruptionAndResourcePaths() {
        byte[] whs = save("test001.mzp");
        whs[24] ^= 1;
        assertThrows(IOException.class, () -> SteamScene.graphics(whs));
        assertThrows(IOException.class, () -> SteamScene.graphics(save("../test001.mzp")));
    }
}
