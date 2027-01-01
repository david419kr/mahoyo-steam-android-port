package org.mahoyo.port;
import java.nio.file.*;
import java.nio.*;
import java.util.*;
public class ComparePort {
  public static void main(String[] args)throws Exception {
    byte[] a=Files.readAllBytes(Path.of(args[0])), b=Files.readAllBytes(Path.of(args[1]));
    if (args[1].endsWith(".sud")){
      int body=512+248*140*3;
      SteamSlot ap=SteamSlot.parse(a), bp=SteamSlot.parse(b);
      if (ap.pc!=bp.pc||ap.textId!=bp.textId||ap.time!=bp.time) throw new AssertionError("Header");
      a=SteamSaveCodec.latest(Arrays.copyOfRange(a,body+4,a.length-516));
      b=SteamSaveCodec.latest(Arrays.copyOfRange(b,body+4,b.length-516));
    } else a=SteamSaveCodec.unpack(a);
    if(!Arrays.equals(a,b)) throw new AssertionError("Mismatch at "+Arrays.mismatch(a,b)+" / "+a.length+" vs "+b.length);
    System.out.println("Android verified "+a.length+" expanded bytes");
  }
}
