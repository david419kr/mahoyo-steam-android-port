package org.mahoyo.port;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.regex.Pattern;

/** Merge only monotonic progress. Input and output Witch.gdb bytes are the decoded payload. */
final class SteamCloudProgress {
    private static final int HEADER = 128, SETTINGS = 364;
    private static final int UNLOCK_MASK = (1 << 1) | (1 << 8) | (1 << 9);
    private static final String SHARED = "shared.whp", SEEN = "seen-images.whp";
    private static final Pattern IMAGE = Pattern.compile("img[0-9]{4}\\.mzp");
    private SteamCloudProgress() {}

    static Map<String,byte[]> merge(byte[] decodedGdb, Map<String,byte[]> android) throws IOException {
        Map<String,byte[]> changes = new LinkedHashMap<>();
        // The PC also tracks script-specific read positions, settings and other state
        // for which the port has no equivalent. Never create or reset that database.
        if (decodedGdb == null) return changes;
        if (decodedGdb.length < HEADER + SETTINGS ||
                !"WitchProject_03\0".equals(new String(decodedGdb,0,16,StandardCharsets.US_ASCII)))
            throw new IOException("Unknown Steam progress format");
        ByteBuffer pc = little(decodedGdb.clone());
        int numbers = pc.getInt(44), bits = pc.getInt(52), images = pc.getInt(60), settings = pc.getInt(68);
        // Relative section starts and lengths must describe the complete backing array.
        if (pc.getInt(36) != 0 || numbers < 0 || numbers != pc.getInt(40) ||
                pc.getInt(48) != 1028 || bits != numbers + 1028L ||
                pc.getInt(56) != 260 || images != bits + 260L ||
                pc.getInt(64) < 4 || settings != (long) images + pc.getInt(64) ||
                settings != decodedGdb.length - HEADER - SETTINGS ||
                pc.getInt(HEADER + numbers) != 256 || pc.getInt(HEADER + bits) != 2048)
            throw new IOException("Unsupported Steam progress layout");

        mergeUnlocks(pc, HEADER + numbers + 4, HEADER + bits + 4, android.get(SHARED), changes);
        byte[] updated = mergeImages(pc, HEADER + images, HEADER + settings, android.get(SEEN), changes);
        if (!Arrays.equals(decodedGdb, updated)) changes.put("Witch.gdb", updated);
        return changes;
    }

    private static void mergeUnlocks(ByteBuffer pc, int numbers, int bits, byte[] local,
                                     Map<String,byte[]> changes) throws IOException {
        SaveCommon.Shared shared = local == null ? null : new SaveCommon.Shared(SaveCommon.payload(local));
        int[] vars = shared == null ? new int[4096] : Arrays.copyOf(shared.variables, 4096);
        byte[] flags = shared == null ? new byte[16384] : Arrays.copyOf(shared.flags, 16384);
        int maskAt = numbers + 26 * 4;
        int pcMask = pc.getInt(maskAt);
        boolean changed = (pcMask & UNLOCK_MASK & ~vars[26]) != 0;
        pc.putInt(maskAt, pcMask | (vars[26] & UNLOCK_MASK));
        vars[26] |= pcMask & UNLOCK_MASK;
        // Story, archive, gallery and clear flags, then unlocked music. Do not
        // propagate unknown bits or paired navigation values in numeric slots 8/9.
        for (int i = 0; i <= 321; i++) {
            if (i > 206 && i < 256) continue;
            int at = bits + i / 8, mask = 1 << (i % 8);
            if (flags[i] != 0) pc.put(at, (byte)(pc.get(at) | mask));
            else if ((pc.get(at) & mask) != 0) {
                flags[i] = 1;
                changed = true;
            }
        }
        if (!changed) return;
        long generation = shared == null ? 0 : shared.generation;
        if (generation >= Long.MAX_VALUE - 1) throw new IOException("Progress counter exhausted");
        ByteBuffer out = little(new byte[26 + vars.length*4 + flags.length]);
        out.put("WOHSHARED1".getBytes(StandardCharsets.US_ASCII)).putLong(generation + 1)
                .putInt(vars.length).putInt(flags.length);
        for (int value : vars) out.putInt(value);
        out.put(flags);
        changes.put(SHARED, SaveCommon.container(out.array()));
    }

    private static byte[] mergeImages(ByteBuffer pc, int start, int end, byte[] local,
                                      Map<String,byte[]> changes) throws IOException {
        int count = pc.getInt(start), at = start + 4;
        if (count < 0 || count > end - at) throw new IOException("Invalid image count");
        Set<String> known = new HashSet<>();
        StringBuilder incoming = new StringBuilder("WOHSEEN1\n");
        for (int i = 0; i < count; i++) {
            int first = at;
            while (at < end && pc.get(at) != 0) at++;
            if (at == end || at == first) throw new IOException("Invalid Steam image name");
            // Unknown names remain byte-for-byte in the PC record.
            if (at - first == 11) {
                String name = new String(pc.array(), first, 11, StandardCharsets.US_ASCII);
                if (IMAGE.matcher(name).matches() && known.add(name))
                    incoming.append('"').append(name).append("\"\n");
            }
            at++;
        }
        if (at != end) throw new IOException("Unexpected Steam image data");
        byte[] mobile = SaveCommon.merge(SEEN, local,
                SaveCommon.container(incoming.toString().getBytes(StandardCharsets.US_ASCII)));
        if (!known.isEmpty() && !Arrays.equals(mobile, local)) changes.put(SEEN, mobile);
        // SaveCommon canonicalizes the registry to one quoted entry per line.
        List<String> append = new ArrayList<>();
        for (String line : new String(SaveCommon.payload(mobile), StandardCharsets.UTF_8).split("\n")) {
            if (line.length() != 13) continue;
            String name = line.substring(1,12);
            if (IMAGE.matcher(name).matches() && known.add(name)) append.add(name);
        }
        if (append.isEmpty()) return pc.array();
        int added = append.size() * 12;
        ByteBuffer result = little(new byte[pc.capacity() + added]);
        result.put(pc.array(), 0, end);
        for (String name : append) result.put(name.getBytes(StandardCharsets.US_ASCII)).put((byte)0);
        result.put(pc.array(), end, SETTINGS);
        result.putInt(start, count + append.size());
        result.putInt(64, pc.getInt(64) + added);
        result.putInt(68, pc.getInt(68) + added);
        return result.array();
    }

    private static ByteBuffer little(byte[] bytes) {
        return ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN);
    }
}
