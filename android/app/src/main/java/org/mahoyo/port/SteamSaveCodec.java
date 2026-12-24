package org.mahoyo.port;

import java.io.*;
import java.nio.*;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;

/** Steam save compression. The checksum is over the stored bytes, before expansion. */
final class SteamSaveCodec {
    private static final byte[] SDC="SDC FORMAT 1.00\0".getBytes(StandardCharsets.US_ASCII);
    private static final byte[] DCFS="DCFS FORMAT 1.00".getBytes(StandardCharsets.US_ASCII);
    private static final int LIMIT=32*1024*1024;
    static ByteBuffer buffer(int size){return ByteBuffer.allocate(size).order(ByteOrder.LITTLE_ENDIAN);}
    static ByteBuffer wrap(byte[] data){return ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN);}
    static void require(boolean valid)throws IOException {if(!valid)throw new IOException("Invalid Steam save record");}
    static byte[] read(ByteBuffer input,int count)throws IOException {
        require(count>=0 && count<=input.remaining() && count<=LIMIT);
        byte[] bytes=new byte[count];input.get(bytes);return bytes;
    }
    static byte[] unpack(byte[] file)throws IOException {
        ByteBuffer in=wrap(file);
        require(file.length>=32 && Arrays.equals(read(in,16),SDC));
        int seed=in.getInt(),length=in.getInt(),size=in.getInt(),checksum=in.getInt();
        require(length==in.remaining() && size>0 && size<=LIMIT && size<=9L*length);
        byte[] data=read(in,length);
        require(filter(data,seed,false)==checksum);
        byte[] out=new byte[size];
        int at=0;
        for(int i=0;i<length;){
            int tag=data[i++]&255;
            if(tag<128){
                int n=tag+1;
                require(i+n<=length && at+n<=size);
                System.arraycopy(data,i,out,at,n);at+=n;i+=n;
            }else{
                require(i<length);
                int count=((tag>>>3)&15)+2, distance=((tag&7)<<8)+(data[i++]&255)+2;
                require(distance<=at && at+count<=size);
                for(int j=0;j<count;j++,at++)out[at]=out[at-distance];
            }
        }
        require(at==size);
        return out;
    }
    // SDC stores the millisecond field in the header. Its byte filter samples
    // the high word before the increment, including at a low-word rollover.
    private static int filter(byte[] data,int seed,boolean write){
        int sum=0,xor=0;
        for(int i=0;i<data.length;i++){
            int product=seed*0x15a4e35;
            seed=product+1;
            int value=data[i]&255;
            if(write)value=(value+(product>>>16))&255;
            sum+=value;xor^=value;
            data[i]=(byte)(write?value:value-(product>>>16));
        }
        return (sum&65535)|(xor<<16);
    }
    static byte[] pack(byte[] raw)throws IOException {
        require(raw.length>0 && raw.length<=LIMIT);
        // The Steam reader accepts literal blocks of up to 128 bytes.
        ByteArrayOutputStream out=new ByteArrayOutputStream();
        for(int i=0;i<raw.length;i+=128){
            int n=Math.min(128,raw.length-i);
            out.write(n-1);out.write(raw,i,n);
        }
        byte[] data=out.toByteArray();
        int seed=(int)(System.currentTimeMillis()%1000);
        int check=filter(data,seed,true);
        return buffer(32+data.length).put(SDC).putInt(seed).putInt(data.length)
                .putInt(raw.length).putInt(check).put(data).array();
    }
    private static void varint(ByteArrayOutputStream out,int value){
        while(value>=128){out.write((value&127)|128);value>>>=7;}
        out.write(value);
    }
    private static int varint(ByteBuffer in)throws IOException {
        int n=0;
        for(int i=0;i<28;i+=7){
            require(in.hasRemaining());
            int x=in.get()&255;n|=(x&127)<<i;
            if(x<128)return n;
        }
        throw new IOException("Invalid Steam save run length");
    }
    // The PC loader pops two checkpoints before resuming. Initialize its
    // current and fallback caches to the same verified stop. DCFS can
    // reference a whole identical record in a single copy run.
    static byte[] checkpoint(byte[] state)throws IOException {
        ByteArrayOutputStream runs=new ByteArrayOutputStream();
        varint(runs,state.length);
        int i=0;
        while(i<state.length){
            int start=i;
            while(i<state.length && state[i]==0)i++;
            varint(runs,i-start);
            if(i==state.length)break;
            start=i++;
            while(i<state.length && (state[i]!=0 || i+1<state.length && state[i+1]!=0))i++;
            varint(runs,i-start);runs.write(state,start,i-start);
        }
        int record=12+runs.size();
        ByteArrayOutputStream copy=new ByteArrayOutputStream();
        varint(copy,record);
        return pack(buffer(28+record+copy.size()).put(DCFS).putInt(2).putInt(record).putInt(record)
                .putInt(1).putInt(state.length).putInt(runs.size()).put(runs.toByteArray()).put(copy.toByteArray()).array());
    }
    static byte[] latest(byte[] packed)throws IOException {
        ByteBuffer in=wrap(unpack(packed));
        require(in.remaining()>=24 && Arrays.equals(read(in,16),DCFS));
        int count=in.getInt();
        require(count>=2 && count<=8192 && in.remaining()>=4*count);
        int[] sizes=new int[count];int total=0;
        for(int i=0;i<count;i++){
            int n=in.getInt();require(n>=12 && n<=LIMIT-total);sizes[i]=n;total+=n;
        }
        // DCFS copies from a fixed distance (the first record's length),
        // even if intervening snapshots have grown or shrunk.
        byte[] history=new byte[total];
        require(in.remaining()>=sizes[0]);
        in.get(history,0,sizes[0]);
        int at=sizes[0];
        for(int i=1;i<count;i++){
            int end=at+sizes[i];boolean literal=false;
            while(at<end){
                int n=varint(in);require(n<=end-at);
                if(literal){require(n<=in.remaining());in.get(history,at,n);}
                else for(int j=at;j<at+n;j++)history[j]=history[j-sizes[0]];
                at+=n;literal=!literal;
            }
        }
        require(!in.hasRemaining());
        ByteBuffer record=wrap(history);record.position(total-sizes[count-1]);
        require(record.getInt()==1);
        int size=record.getInt();
        require(size>0 && size<=LIMIT && record.getInt()==record.remaining() && varint(record)==size);
        byte[] state=new byte[size];at=0;
        while(at<size){
            int zeros=varint(record);require(zeros<=size-at);at+=zeros;
            if(at==size)break;
            int n=varint(record);require(n>0 && n<=size-at && n<=record.remaining());
            record.get(state,at,n);at+=n;
        }
        require(!record.hasRemaining());return state;
    }
}
