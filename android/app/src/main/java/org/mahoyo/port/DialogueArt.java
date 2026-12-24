package org.mahoyo.port;

import android.graphics.*;
import java.io.*;

/** Immutable original pixels, loaded once and shared by live Canvas and frozen frames. */
final class DialogueArt {
    private static volatile Bitmap window,cursor,book;
    private static String sourceKey="";
    static synchronized void load(GameResources resources){
        try{
            GameAsset w=resources.file("images/txtwindow00.mzp.png"),c=resources.file("images/linebreak_a.cbg.png");
            String key=w.key()+"|"+c.key();if(window!=null&&key.equals(sourceKey))return;
            BitmapFactory.Options options=new BitmapFactory.Options();options.inScaled=false;options.inPremultiplied=false;
            Bitmap panel=w.bitmap(options);options.inPremultiplied=true;Bitmap drop=c.bitmap(options);
            if(panel==null||drop==null||panel.getWidth()!=1920||panel.getHeight()!=1080||drop.getWidth()!=900||drop.getHeight()!=124)throw new IOException("Invalid original dialogue artwork");
            int[] pixels=new int[panel.getWidth()*panel.getHeight()];panel.getPixels(pixels,0,panel.getWidth(),0,0,panel.getWidth(),panel.getHeight());DialoguePixels.removeBackdrop(pixels);
            Bitmap ornament=Bitmap.createBitmap(pixels,panel.getWidth(),panel.getHeight(),Bitmap.Config.ARGB_8888);panel.recycle();cursor=drop;book=loadBook(resources,options);window=ornament;sourceKey=key;
        }catch(IOException error){throw new IllegalStateException("Original dialogue artwork unavailable",error);}
    }
    private static Bitmap loadBook(GameResources resources,BitmapFactory.Options options){
        try{
            Bitmap sheet=resources.file("images/pagebreak_a.cbg.png").bitmap(options);
            if(sheet!=null&&sheet.getWidth()==1200&&sheet.getHeight()==120)return sheet;
        }catch(IOException|IllegalArgumentException unavailable){
            // Keep the line cursor usable if this installation lacks the page sheet.
        }
        return null;
    }
    static void frame(Canvas canvas,RectF box,boolean split,float alpha){
        Bitmap image=window;if(image==null||alpha<=0)return;Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG);paint.setAlpha(Math.round(255*Math.min(1,alpha)));
        float strip=Math.min(box.height()*(split?.13f:.10f),box.width()/1920f*96);
        canvas.drawBitmap(image,new Rect(0,0,1920,96),new RectF(box.left,box.top,box.right,box.top+strip),paint);
        canvas.drawBitmap(image,new Rect(0,984,1920,1080),new RectF(box.left,box.bottom-strip,box.right,box.bottom),paint);
    }
    static void cursor(Canvas canvas,float x,float baseline,float font,boolean page,float alpha,boolean animated){
        Bitmap sheet=book;
        boolean turn=page&&sheet!=null;
        Bitmap image=turn?sheet:cursor;if(image==null)return;int frame=animated?(int)((android.os.SystemClock.uptimeMillis()/50)%40):0,col=frame%20,row=frame/20;
        Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG);paint.setAlpha(Math.round(255*Math.max(0,Math.min(1,alpha))));
        // Both sheets have 20 columns and two rows, with unused pixels below the last row.
        int w=turn?60:45,h=turn?50:56;
        canvas.drawBitmap(image,new Rect(col*w,row*h,(col+1)*w,(row+1)*h),cursorBounds(x,baseline,font,turn),paint);
    }
    static float cursorWidth(float font,boolean page){return font*(page?1.10f:.70f);}
    static RectF cursorBounds(float x,float baseline,float font,boolean page){
        float width=cursorWidth(font,page);
        if(page)return new RectF(x,baseline-font*.75f,x+width,baseline-font*.75f+width*50/60);
        float height=width*56/45;
        return new RectF(x-font*.12f,baseline-font*.48f,x-font*.12f+width,baseline-font*.48f+height);
    }
}
