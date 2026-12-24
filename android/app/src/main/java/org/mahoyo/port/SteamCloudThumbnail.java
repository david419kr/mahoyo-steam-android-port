package org.mahoyo.port;

import android.graphics.*;
import org.json.JSONObject;
import java.io.*;
import java.nio.charset.StandardCharsets;
import static org.mahoyo.port.SteamSlot.*;

/** Convert between the PC slot's 24-bit thumbnail and the bound WHT1 sidecar. */
final class SteamCloudThumbnail {
    static byte[] pixels(File file)throws IOException{
        byte[] result=new byte[PIXELS];
        if(file==null)return result;
        try(DataInputStream in=new DataInputStream(new FileInputStream(file))){
            if(in.readInt()!=0x57485431)return result;
            int meta=in.readInt();
            if(meta<1||meta>4096||in.skipBytes(meta)!=meta)return result;
            int length=in.readInt();if(length<1||length>1048576)return result;
            byte[] data=new byte[length];in.readFully(data);
            BitmapFactory.Options options=new BitmapFactory.Options();options.inJustDecodeBounds=true;
            BitmapFactory.decodeByteArray(data,0,length,options);
            if(options.outWidth<=0||options.outWidth>1024||options.outHeight<=0||options.outHeight>1024)return result;
            Bitmap original=BitmapFactory.decodeByteArray(data,0,length);
            if(original==null)return result;
            Bitmap bitmap=Bitmap.createScaledBitmap(original,WIDTH,HEIGHT,true);
            int[] colors=new int[WIDTH*HEIGHT];bitmap.getPixels(colors,0,WIDTH,0,0,WIDTH,HEIGHT);
            if(bitmap!=original)bitmap.recycle();
            original.recycle();
            int i=0;
            for(int c:colors){result[i++]=(byte)c;result[i++]=(byte)(c>>>8);result[i++]=(byte)(c>>>16);}
        }
        return result;
    }
    static void sidecar(byte[] sud,SlotSaveMetadata meta,File file)throws Exception{
        int[] colors=new int[WIDTH*HEIGHT];
        int i=512;
        for(int j=0;j<colors.length;j++){
            colors[j]=0xff000000|(sud[i++]&255)|((sud[i++]&255)<<8)|((sud[i++]&255)<<16);
        }
        Bitmap bitmap=Bitmap.createBitmap(colors,WIDTH,HEIGHT,Bitmap.Config.ARGB_8888);
        ByteArrayOutputStream jpeg=new ByteArrayOutputStream();
        try{if(!bitmap.compress(Bitmap.CompressFormat.JPEG,88,jpeg))throw new IOException("Thumbnail encoding failed");}
        finally{bitmap.recycle();}
        byte[] json=new JSONObject().put("sha256",meta.sha256).put("size",meta.size).put("modified",meta.modified)
                .toString().getBytes(StandardCharsets.UTF_8);
        try(DataOutputStream out=new DataOutputStream(new FileOutputStream(file))){
            out.writeInt(0x57485431);out.writeInt(json.length);out.write(json);out.writeInt(jpeg.size());jpeg.writeTo(out);
        }
    }
}
