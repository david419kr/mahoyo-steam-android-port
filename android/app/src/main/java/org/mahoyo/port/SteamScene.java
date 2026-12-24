package org.mahoyo.port;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.BufferUnderflowException;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import java.util.zip.CRC32;

import static org.mahoyo.port.SteamSaveCodec.*;

/** Encodes the static scene at a dialogue checkpoint. Live effect jobs and fades are not portable. */
final class SteamScene {
    private SteamScene() {}

    private static final class Layer {
        int z, matrix;
        double x, y, width, height, alpha;
        String image;
        String[] host;
    }
    private static final class Sound {
        String name;
        boolean loop;
        int volume, pan = 64;
    }
    private final Layer[] layers = new Layer[64];
    private final Map<String,Sound> sounds = new HashMap<>();
    private boolean visible = true;
    private int mode;

    private static void skip(ByteBuffer b, int size) throws IOException {
        require(size >= 0 && size <= b.remaining());
        b.position(b.position() + size);
    }
    private static String string(ByteBuffer b, int limit) throws IOException {
        int n = b.getInt();
        require(n >= 0 && n <= limit);
        return new String(read(b,n), StandardCharsets.UTF_8);
    }
    private static double finite(double n) throws IOException {
        require(Double.isFinite(n) && Math.abs(n) <= 16777216);
        return n;
    }
    private static double number(String s) throws IOException {
        return finite(Double.parseDouble(s));
    }
    private static void name(ByteBuffer b, String value, String suffix) throws IOException {
        require(value.length() <= 120 && value.matches("[A-Za-z0-9_+.-]+") &&
                !value.contains("..") && value.endsWith(suffix));
        b.put(value.getBytes(StandardCharsets.US_ASCII)).put((byte)0);
    }
    private static SteamScene parse(byte[] whs) throws IOException {
        try {
            SteamScene scene = new SteamScene();
            scene.readScene(whs);
            return scene;
        } catch (BufferUnderflowException | IllegalArgumentException | IndexOutOfBoundsException e) {
            throw new IOException("Invalid Android scene", e);
        }
    }
    private void readScene(byte[] whs) throws IOException {
        ByteBuffer b = wrap(whs);
        require(Arrays.equals(read(b,8), "WOHSAVE2".getBytes(StandardCharsets.US_ASCII)));
        require(b.getInt() == whs.length - 16);
        CRC32 crc = new CRC32();
        crc.update(whs,16,whs.length-16);
        require(b.getInt() == (int)crc.getValue());
        skip(b,b.getInt()); // VM
        int count = b.getInt();
        require(count >= 0 && count <= layers.length);
        for (int i=0; i<count; i++) {
            int id = b.getInt();
            require(id >= 0 && id < layers.length && layers[id] == null);
            Layer l = layers[id] = new Layer();
            l.z = b.getInt();
            l.image = string(b,256);
            skip(b,b.getInt()); // kind
            skip(b,b.getInt()); // solid colour, identified by its base image below
            l.x = finite(b.getDouble());
            l.y = finite(b.getDouble());
            l.width = finite(b.getDouble());
            l.height = finite(b.getDouble());
            l.alpha = finite(b.getDouble());
            skip(b,20);
        }
        int channels = b.getInt();
        require(channels >= 0 && channels <= 128);
        for (int i=0; i<channels; i++) {
            Sound s = new Sound();
            s.name = string(b,256);
            String channel = string(b,32);
            s.loop = b.getInt() != 0;
            s.volume = (int)Math.round(100 * Math.min(1,Math.max(0,finite(b.getDouble()))));
            sounds.put(channel,s);
        }
        int history = b.getInt();
        require(history >= 0 && history <= 512);
        for (int i=0; i<=history; i++) skip(b,b.getInt()); // includes current paragraph
        skip(b,8);
        String[] lines = string(b,1<<20).split("\n");
        require(!b.hasRemaining() && lines[0].matches("WOHHOST(1[2-9]|2[0-3])") &&
                Integer.parseInt(lines[1]) == count);
        for (int i=0; i<count; i++) {
            String[] h = lines[2+i].split(" ");
            require(h.length == 31);
            int id = Integer.parseInt(h[0]);
            require(id >= 0 && id < layers.length && layers[id] != null && layers[id].host == null);
            layers[id].host = h;
        }
        for (int i=2+count; i<lines.length; i++) {
            if (lines[i].startsWith("WINDOWFADE2 ")) {
                String[] f = lines[i].split(" ");
                visible = "1".equals(f[1]);
                mode = Integer.parseInt(f[3]);
                require(mode == 0 || mode == 1);
            } else if (lines[i].equals("GEOMETRYMODES1 " + count)) {
                for (int k=0; k<count; k++) {
                    String[] f = lines[++i].split(" ");
                    int id = Integer.parseInt(f[0]);
                    require(id >= 0 && id < layers.length && layers[id] != null);
                    layers[id].matrix = Integer.parseInt(f[1]);
                }
            } else if (lines[i].equals("AUDIOPAN1 " + channels)) {
                for (int k=0; k<channels; k++) {
                    String[] f = lines[++i].split(" ");
                    Sound s = sounds.get(f[0].replace("\"",""));
                    require(s != null);
                    s.pan = (int)Math.round(Math.min(128,Math.max(0,number(f[1]))));
                }
                break;
            }
        }
    }

    private static void layer(ByteBuffer b, Layer l) throws IOException {
        if (l == null) { b.put((byte)0); return; }
        String[] h = l.host;
        String base = h[6].substring(1,h[6].length()-1);
        require(h[6].equals("\"" + base + "\""));
        if (base.isEmpty() && l.image.isEmpty()) { b.put((byte)0); return; }
        b.put((byte)1).put((byte)0);
        name(b,base.isEmpty() ? l.image : base,".mzp");
        // The PC records use 640-unit coordinates, distinct draw offsets and rotation pivots.
        double ox = number(h[26])/3, oy = number(h[27])/3;
        double u = number(h[28]), sx = number(h[29]), sy = number(h[30]);
        double px = number(h[2]), py = number(h[3]);
        double originX = u*sx == 0 ? -ox : finite(l.width*px/(3*u*sx));
        double originY = u*sy == 0 ? -oy : finite(l.height*py/(3*u*sy));
        int decimal = Integer.parseInt(h[15]), rgb = Integer.parseInt(h[11]);
        b.putInt(0).putInt(decimal%10).putInt(decimal/10).putInt(0).putInt(0).putInt(256);
        b.putInt(Integer.parseInt(h[9])).putInt(Integer.parseInt(h[12])).putInt(Integer.parseInt(h[10]));
        b.putInt(rgb >>> 16 & 255).putInt(rgb >>> 8 & 255).putInt(rgb & 255);
        b.putFloat((float)finite((l.x+l.width*px)/3-ox-originX));
        b.putFloat((float)finite((l.y+l.height*py)/3-oy-originY));
        b.putFloat((float)ox).putFloat((float)oy);
        b.putInt(Integer.parseInt(h[16])).putInt(Integer.parseInt(h[17])).putInt(Integer.parseInt(h[18]));
        b.putInt((int)Math.round(originX)).putInt((int)Math.round(originY));
        b.putFloat((float)u).putFloat((float)sx).putFloat((float)sy);
        b.putInt(l.matrix).putFloat((float)number(h[1]));
        b.putInt((int)Math.round(Math.max(0,Math.min(1,l.alpha))*65536)).putInt(l.z);
        b.putInt(Integer.parseInt(h[7])).putInt(Integer.parseInt(h[8]));
        int parent = Integer.parseInt(h[25]);
        require(parent >= -1 && parent < 64);
        b.putInt(parent).putInt(0);
        // The native window stores XYWH, edge softness, then optional colour.
        for (int k=19;k<=22;k++) b.putInt(Integer.parseInt(h[k]));
        int colour = Integer.parseInt(h[23]);
        b.putInt(Integer.parseInt(h[24])).put((byte)(colour == 0 ? 0 : 1)).putInt(colour);
        b.putInt(Integer.parseInt(h[13])).putInt(Integer.parseInt(h[14]));
    }

    private static void windowState(ByteBuffer b, boolean visible, int mode) {
        b.put((byte)1).put((byte)(visible ? 1 : 0)).put((byte)mode).put((byte)1);
        b.putInt(2);
        for (int i=0; i<5; i++) b.putInt(0);
    }
    private void channels(ByteBuffer b, String kind, int count) throws IOException {
        b.putInt(count);
        for (int i=0; i<count; i++) {
            Sound s = sounds.get(kind.equals("se") ? kind+i : i==0 ? kind : "");
            if (s == null) { b.put((byte)0); continue; }
            b.put((byte)1);
            name(b,s.name,".hw");
            if (kind.equals("voice")) b.putInt(0);
            else b.put((byte)0);
            b.putInt(s.volume).putInt(s.pan).putInt(s.loop ? 1 : 0);
        }
        b.putInt(count).put(new byte[count]); // pending channel jobs
    }
    static byte[] graphics(byte[] whs) throws IOException {
        SteamScene scene = parse(whs);
        ByteBuffer b = buffer(32768);
        b.put((byte)1).putInt(0).putInt(0).put(new byte[3]).putInt(64);
        for (Layer l : scene.layers) layer(b,l);
        windowState(b,scene.visible,scene.mode);
        b.put((byte)0);
        // Keep all native slot counts even when no animation is in flight.
        for (int i=0; i<7; i++) b.putInt(65).put(new byte[65]);
        b.putInt(64).put(new byte[64]);
        b.putInt(0).put((byte)1);
        windowState(b,scene.visible,scene.mode);
        b.put((byte)0).putInt(64).put(new byte[64]).put((byte)0);
        scene.channels(b,"bgm",2);
        scene.channels(b,"se",20);
        scene.channels(b,"voice",1);
        b.putInt(0);
        return Arrays.copyOf(b.array(),b.position());
    }
    static byte[] window(byte[] whs) throws IOException {
        SteamScene scene = parse(whs);
        return buffer(6).put((byte)1).putInt(0).put((byte)scene.mode).array();
    }
}
