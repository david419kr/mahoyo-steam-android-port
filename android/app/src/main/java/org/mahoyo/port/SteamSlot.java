package org.mahoyo.port;

import java.io.*;
import java.nio.*;
import java.nio.charset.StandardCharsets;
import java.time.*;
import java.util.*;
import static org.mahoyo.port.SteamSaveCodec.*;

/** One native manual slot. Only trusted local scripts are replayed on import. */
final class SteamSlot {
    static final int WIDTH=248, HEIGHT=140, PIXELS=WIDTH*HEIGHT*3, BODY=512+PIXELS;
    final String module;
    final int pc,textId,section,page;
    final long time;
    private String controls;
    private byte[] checkpointVm;
    boolean matches(byte[] whs,long modified)throws IOException{
        return modified==time && Arrays.equals(machine(whs),checkpointVm);
    }
    String replay(String leaf){return module+" "+textId+" "+pc+" "+leaf+controls;}
    SteamSlot(String name,int pc,int text,int section,int page,long time){
        this.module=name;this.pc=pc;this.textId=text;this.section=section;this.page=page;this.time=time;
    }
    static String name(int slot){return String.format(Locale.ROOT,"WitchOnTheHolyNight%03d.sud",slot-1);}
    private static String field(byte[] bytes,int pos,int size)throws IOException {
        int end=pos;while(end<pos+size && bytes[end]!=0)end++;
        require(end<pos+size);return new String(bytes,pos,end-pos,StandardCharsets.US_ASCII);
    }
    static SteamSlot parse(byte[] sud)throws IOException {
        require(sud.length>=BODY+520);
        ByteBuffer in=wrap(sud);
        require(in.getInt()==65536);
        String name=field(sud,284,128),text=field(sud,24,256);
        require(name.matches("(?i)[a-z0-9_]+\\.chs") && (text.isEmpty()||text.matches("\\$[0-9]{6}")));
        int pc=in.getInt(412), section=in.getInt(416),page=in.getInt(420);
        require(section>=0 && section<249 && pc>=48 && (pc&3)==0);
        in.position(BODY);
        byte[] state=latest(read(in,in.getInt()));
        require(in.remaining()>=516);
        int second=in.getInt();require(second==in.remaining()-512);
        if(second!=0)unpack(read(in,second));
        ByteBuffer data=wrap(state);
        require(data.remaining()>=20);data.getInt();
        byte[] vm=read(data,data.getInt());
        require(vm.length>=79308 && wrap(vm).getInt(4104)==pc && field(vm,79140,128).equalsIgnoreCase(name));
        for(int i=0;i<3;i++){require(data.remaining()>=4);read(data,data.getInt());}
        require(!data.hasRemaining());
        try{
            long utc=LocalDateTime.of(in.getShort(4),in.getShort(6),in.getShort(10),in.getShort(12),
                    in.getShort(14),in.getShort(16),in.getShort(18)*1000000).toInstant(ZoneOffset.UTC).toEpochMilli();
            SteamSlot result=new SteamSlot(name,pc,text.isEmpty()?-1:Integer.parseInt(text.substring(1)),section,page,utc);
            result.checkpointVm=vm;
            ByteBuffer memory=wrap(vm);
            require(memory.getInt(69652)==1280);
            StringBuilder args=new StringBuilder();
            for(int index:new int[]{23,24,26,500,459})args.append(' ').append(memory.getInt(69656+index*4));
            result.controls=args.toString();
            return result;
        }catch(DateTimeException e){throw new IOException("Invalid Steam save time",e);}
    }
    private static byte[] blob(ByteBuffer in,int stride)throws IOException {
        int n=in.getInt();require(n>=0 && n<=in.remaining()/stride);return read(in,n*stride);
    }
    private static void block(ByteBuffer out,byte[] bytes){out.putInt(bytes.length).put(bytes);}
    private byte[] machine(byte[] whs)throws IOException {
        try{
            ByteBuffer input=wrap(whs);input.position(16);
            ByteBuffer in=wrap(blob(input,1));
            require(Arrays.equals(read(in,8),"WOHVM002".getBytes(StandardCharsets.US_ASCII)));
            require(in.getInt()==pc+4 && in.getInt()==0);
            int top=in.getInt(),line=in.getInt();in.position(44);
            blob(in,1);blob(in,1);
            byte[] script=blob(in,1),locals=blob(in,1),strings=blob(in,1);
            blob(in,1);
            byte[] active=blob(in,4),stack=blob(in,4),vars=blob(in,4);
            blob(in,4);byte[] flags=blob(in,1);blob(in,1);
            require(in.getInt()==1 && module.equalsIgnoreCase(new String(blob(in,1),StandardCharsets.UTF_8)));
            require(in.getInt()==0 && in.getInt()==script.length && in.getInt()==48);
            require(in.getInt()==0 && in.getInt()==0); // No cross-module calls or open scopes.
            require(locals.length==65536 && strings.length==4096 && stack.length==4096 &&
                    vars.length==5120 && flags.length==2048 && active.length<=stack.length);
            int op=wrap(script).getInt(pc);
            require(textId>=0 ? op==0x140 : op==0x13c);
            // The port serializes after executing the stop. The PC retries it,
            // so include the popped operands still present in the stack cells.
            int depth=active.length/4+(textId>=0?5:1);
            require(depth<=1024);
            System.arraycopy(active,0,stack,0,active.length);
            if(textId>=0){
                int ptr=wrap(stack).getInt(4*(depth-1));
                require(ptr>=0 && ptr<=script.length-8 && field(script,ptr,script.length-ptr)
                        .contains(String.format(Locale.ROOT,"$%06d",textId)));
            }
            ByteBuffer out=buffer(79308);
            out.putInt(1024).put(stack).putInt(depth).putInt(pc);
            block(out,locals);out.putInt(top).putInt(1280).put(vars).putInt(2048);
            byte[] bits=new byte[256];
            for(int i=0;i<flags.length;i++)if(flags[i]!=0)bits[i/8]|=1<<(i%8);
            out.put(bits).putInt(16).put(strings).putInt(1).put(module.getBytes(StandardCharsets.US_ASCII));
            out.position(79276);out.putInt(48);out.putInt(79296,line);
            return out.array();
        }catch(BufferUnderflowException|IndexOutOfBoundsException|IllegalArgumentException e){
            throw new IOException("Unsupported Android VM state",e);
        }
    }
    byte[] export(byte[] whs,byte[] pixels)throws IOException {
        require(pixels.length==PIXELS && module.length()<128);
        byte[] vm=machine(whs),scene=SteamScene.graphics(whs),window=SteamScene.window(whs);
        byte[] history={1,0,0,0,0,0};
        ByteBuffer data=buffer(20+vm.length+scene.length+window.length+history.length);
        data.putInt(1);block(data,vm);block(data,scene);block(data,window);block(data,history);
        byte[] packed=checkpoint(data.array());
        ByteBuffer out=buffer(BODY+520+packed.length);
        LocalDateTime date=LocalDateTime.ofInstant(Instant.ofEpochMilli(time),ZoneOffset.UTC);
        out.putInt(65536);
        for(int value:new int[]{date.getYear(),date.getMonthValue(),date.getDayOfWeek().getValue()%7,date.getDayOfMonth(),
                date.getHour(),date.getMinute(),date.getSecond(),date.getNano()/1000000})out.putShort((short)value);
        out.putInt(wrap(vm).getInt(69656+4*23));
        if(textId>=0)out.put(String.format(Locale.ROOT,"$%06d",textId).getBytes(StandardCharsets.US_ASCII));
        out.position(280);out.putInt(textId<0?0:2).put(module.getBytes(StandardCharsets.US_ASCII));
        out.position(412);out.putInt(pc).putInt(section).putInt(page);
        out.position(512);out.put(pixels);block(out,packed);out.putInt(0);
        byte[] result=out.array();
        SteamSlot check=parse(result);
        require(check.textId==textId && check.pc==pc && check.module.equals(module));
        return result;
    }
}
