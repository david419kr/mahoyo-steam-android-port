package org.mahoyo.port;

import android.app.Dialog;
import android.content.*;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.ColorDrawable;
import android.os.Build;
import android.os.Bundle;
import android.view.*;
import android.widget.*;
import java.text.DateFormat;
import java.util.*;
import java.util.function.BiConsumer;
import java.util.function.Consumer;

/** A fixed header and a dense, responsive grid. No storage or bitmap decode on UI. */
final class SlotGridDialog extends SwipeDialog {
    private final MainActivity owner;
    boolean cloudReady(){return isShowing()&&!dead&&!pullPreview&&!transferring;}
    private final SlotThumbnailStore store;private final boolean saving;private boolean canSave;private BiConsumer<Boolean,SlotThumbnailStore.Entry> selected;
    private List<SlotThumbnailStore.Entry> entries=Collections.emptyList();private GridView grid;private TextView subtitle;private boolean dead,transferring;private Runnable exportAction,importAction;private Consumer<SlotThumbnailStore.Entry> deleteAction;private Button exportButton,importButton;
    SlotGridDialog(MainActivity context,SlotThumbnailStore store,boolean saving,boolean canSave,BiConsumer<Boolean,SlotThumbnailStore.Entry> selected){super(context);owner=context;this.store=store;this.saving=saving;this.canSave=canSave;this.selected=selected;}
    private final TextView[] tabs=new TextView[ManualSlots.PAGES];
    private int page,request;
    private static final String PAGE_KEY="manualSlotPage";
    private LinearLayout pager(){
        LinearLayout row=new LinearLayout(getContext());
        row.setGravity(Gravity.CENTER);
        for(int i=-1;i<=tabs.length;i++){
            int target=i;
            TextView item=label(i<0?"‹":i==tabs.length?"›":String.valueOf(i+1),i<0||i==tabs.length?26:16,0xffa5b8d1);
            item.setGravity(Gravity.CENTER);
            if(i>=0&&i<tabs.length)tabs[i]=item;
            item.setOnClickListener(v->changePage(target<0?page-1:target==tabs.length?page+1:target));
            row.addView(item,new LinearLayout.LayoutParams(0,dp(40),1));
        }
        return row;
    }
    private void changePage(int value){
        if(dead||transferring||pullPreview)return;
        int next=Math.floorMod(value,ManualSlots.PAGES);
        if(next==page)return;
        page=next;
        owner.getPreferences(Context.MODE_PRIVATE).edit().putInt(PAGE_KEY,page).apply();
        entries=Collections.emptyList();
        adapter.notifyDataSetChanged();
        grid.setSelection(0);
        reload();
    }
    @Override public boolean onKeyDown(int code,KeyEvent event){
        if(code==KeyEvent.KEYCODE_PAGE_UP||code==KeyEvent.KEYCODE_BUTTON_L1){changePage(page-1);return true;}
        if(code==KeyEvent.KEYCODE_PAGE_DOWN||code==KeyEvent.KEYCODE_BUTTON_R1){changePage(page+1);return true;}
        return super.onKeyDown(code,event);
    }
    void selection(boolean available,BiConsumer<Boolean,SlotThumbnailStore.Entry> listener){canSave=available;selected=listener;}
    void deletion(Consumer<SlotThumbnailStore.Entry> listener){deleteAction=listener;}
    void transfers(Runnable exportAction,Runnable importAction){this.exportAction=exportAction;this.importAction=importAction;if(exportButton!=null){exportButton.setEnabled(!transferring&&exportAction!=null);importButton.setEnabled(!transferring&&importAction!=null);}}
    void transferring(boolean value){transferring=value;setCancelable(!value);transfers(exportAction,importAction);}
    @Override public boolean dispatchTouchEvent(MotionEvent event){return transferring||super.dispatchTouchEvent(event);}
    private Button transferButton(String key,Runnable action){Button button=new Button(getContext());button.setStateListAnimator(null);button.setElevation(0);button.setBackgroundTintList(null);button.setIncludeFontPadding(false);button.setText(UiText.key(getContext(),key));button.setTextSize(12);button.setAllCaps(false);button.setMinWidth(0);button.setMinimumWidth(0);button.setMinHeight(0);button.setMinimumHeight(0);button.setPadding(dp(8),0,dp(8),0);button.setTextColor(0xffd4e4f5);button.setBackground(shape(0xff20344e,6));button.setOnClickListener(v->action.run());return button;}
    @Override protected void onCreate(Bundle state){super.onCreate(state);requestWindowFeature(Window.FEATURE_NO_TITLE);
        LinearLayout body=new LinearLayout(getContext());body.setOrientation(LinearLayout.VERTICAL);body.setBackgroundColor(0xff0b1423);
        LinearLayout header=new LinearLayout(getContext());header.setGravity(Gravity.CENTER_VERTICAL);header.setPadding(dp(20),dp(6),dp(8),dp(6));LinearLayout titles=new LinearLayout(getContext());titles.setOrientation(LinearLayout.VERTICAL);TextView title=label(saving?"セーブ":"ロード",20,0xffeaf1fc);title.setTypeface(null,Typeface.BOLD);titles.addView(title,new LinearLayout.LayoutParams(-1,dp(27)));subtitle=label("保存データを読み込み中…",12,0xffa5b8d1);subtitle.setSingleLine(true);subtitle.setEllipsize(android.text.TextUtils.TruncateAt.END);titles.addView(subtitle);header.addView(titles,new LinearLayout.LayoutParams(0,-2,1));
        if(SteamCloudUi.enabled(owner)){
            boolean compact=getContext().getResources().getConfiguration().screenWidthDp<740;
            Button sync=SteamCloudUi.syncButton(owner,compact);
            LinearLayout.LayoutParams params=new LinearLayout.LayoutParams(-2,dp(44));
            params.rightMargin=dp(6);
            header.addView(sync,params);
        }
        exportButton=transferButton("save_zip_export",()->{if(exportAction!=null)exportAction.run();});importButton=transferButton("save_zip_import",()->{if(importAction!=null)importAction.run();});for(Button action:new Button[]{exportButton,importButton}){LinearLayout.LayoutParams params=new LinearLayout.LayoutParams(-2,dp(44));params.rightMargin=dp(6);header.addView(action,params);}transfers(exportAction,importAction);TextView close=label("×",30,0xffeaf1fc);close.setGravity(Gravity.CENTER);close.setContentDescription(UiText.text(getContext(),"閉じる"));close.setBackground(shape(0xb32c4668,14));close.setClickable(true);close.setOnClickListener(v->cancel());header.addView(close,new LinearLayout.LayoutParams(dp(48),dp(48)));body.addView(header,new LinearLayout.LayoutParams(-1,dp(60)));
        page=Math.floorMod(owner.getPreferences(Context.MODE_PRIVATE).getInt(PAGE_KEY,0),ManualSlots.PAGES);
        grid=new GridView(getContext());
        grid.setPadding(dp(12),dp(3),dp(12),dp(3));
        grid.setHorizontalSpacing(dp(8));
        grid.setVerticalSpacing(dp(6));
        grid.setStretchMode(GridView.STRETCH_COLUMN_WIDTH);
        grid.setNumColumns(ManualSlots.COLUMNS);
        grid.setAdapter(adapter);
        grid.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob)->{
            if(r-l!=or-ol||b-t!=ob-ot)grid.post(adapter::notifyDataSetChanged);
        });
        grid.setOnItemClickListener((parent,view,index,id)->{if(index<entries.size()){SlotThumbnailStore.Entry entry=entries.get(index);if(saving?canSave:entry.exists)selected.accept(saving,entry);}});grid.setOnItemLongClickListener((parent,view,index,id)->{if(!transferring&&!pullPreview&&deleteAction!=null&&index>=0&&index<entries.size()&&entries.get(index).exists)deleteAction.accept(entries.get(index));return true;});body.addView(grid,new LinearLayout.LayoutParams(-1,0,1));
        body.addView(pager(),new LinearLayout.LayoutParams(-1,dp(46)));
        setContentView(body);swipeDismiss(saving?ReaderGesture.SAVE:ReaderGesture.LOAD,()->true);
        reload();
    }
    void reload(){reload(()->{});}
    void reload(Runnable done){
        if(dead||subtitle==null){done.run();return;}
        int serial=++request;
        for(int i=0;i<tabs.length;i++){
            tabs[i].setSelected(i==page);
            tabs[i].setTextColor(i==page?0xffffffff:0xff9fb3c9);
            tabs[i].setBackground(i==page?shape(0xff19536a,9):null);
        }
        store.list(page,(values,used)->{
            if(dead||serial!=request||!isShowing()&&!pullPreview){SlotThumbnailStore.recycle(values);done.run();return;}
            entries=values;
            subtitle.setText(UiText.format(getContext(),"saves_count",used,SlotThumbnailStore.COUNT)+" · "+UiText.key(getContext(),"save_slot_long_press"));
            adapter.notifyDataSetChanged();
            done.run();
        });
    }
    @Override public void show(){super.show();Window window=getWindow();if(window!=null){window.setBackgroundDrawable(new ColorDrawable(pullPreview?Color.TRANSPARENT:0xff0b1423));WindowManager.LayoutParams attrs=window.getAttributes();attrs.layoutInDisplayCutoutMode=Build.VERSION.SDK_INT>=30?WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS:WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;window.setAttributes(attrs);if(Build.VERSION.SDK_INT>=30)window.setDecorFitsSystemWindows(false);window.setLayout(-1,-1);window.setStatusBarColor(0xff0b1423);window.setNavigationBarColor(0xff0b1423);window.getDecorView().setSystemUiVisibility(5894|View.SYSTEM_UI_FLAG_LAYOUT_STABLE|View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION|View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN);}}
    @Override public void dismiss(){dead=true;super.dismiss();if(grid!=null)grid.setAdapter(null);entries=Collections.emptyList();} // HWUI may still reference attached images; release references rather than recycling its draw buffers.
    private final BaseAdapter adapter=new BaseAdapter(){
        @Override public int getCount(){return entries.size();}@Override public Object getItem(int index){return entries.get(index);}@Override public long getItemId(int index){return entries.get(index).slot;}
        @Override public boolean isEnabled(int index){return saving?canSave:entries.get(index).exists;}
        @Override public boolean areAllItemsEnabled(){return false;}
        @Override public View getView(int index,View previous,ViewGroup parent){
            SlotThumbnailStore.Entry entry=entries.get(index);
            int height=Math.max(dp(52),(grid.getHeight()-dp(6)-grid.getVerticalSpacing()*(ManualSlots.ROWS-1))/ManualSlots.ROWS);
            LinearLayout card=new LinearLayout(getContext());
            card.setOrientation(LinearLayout.VERTICAL);
            card.setPadding(dp(4),dp(2),dp(4),dp(4));
            card.setBackground(shape(entry.exists?0xff29445f:0xff182b41,7));
            card.setAlpha(saving||entry.exists?1:.62f);
            String number=String.format(Locale.ROOT,"%03d",entry.slot);
            String date=entry.exists?DateFormat.getDateTimeInstance(DateFormat.SHORT,DateFormat.SHORT,Locale.forLanguageTag(UiText.language())).format(new Date(entry.modified)):"";
            TextView heading=label(number+(entry.exists?"   "+date:""),12,0xffd5e5f5);
            heading.setSingleLine(true);
            heading.setGravity(Gravity.CENTER_VERTICAL);
            heading.setAutoSizeTextTypeUniformWithConfiguration(8,12,1,android.util.TypedValue.COMPLEX_UNIT_SP);
            card.addView(heading,new LinearLayout.LayoutParams(-1,dp(18)));
            FrameLayout preview=new FrameLayout(getContext());
            preview.setBackgroundColor(entry.exists?0xff080f1c:0xff102033);
            if(entry.thumbnail!=null){
                ImageView image=new ImageView(getContext());
                image.setScaleType(ImageView.ScaleType.FIT_CENTER);
                image.setImageBitmap(entry.thumbnail);
                preview.addView(image,new FrameLayout.LayoutParams(-1,-1));
            }else{
                TextView empty=label(entry.exists?"保存データ":"未保存",12,0xff9fb4cd);
                empty.setGravity(Gravity.CENTER);
                preview.addView(empty,new FrameLayout.LayoutParams(-1,-1));
            }
            card.addView(preview,new LinearLayout.LayoutParams(-1,0,1));
            if(height>=dp(128)&&!entry.text.isEmpty()){
                TextView excerpt=label(entry.text,12,0xffeaf1fc);
                excerpt.setMaxLines(2);
                excerpt.setEllipsize(android.text.TextUtils.TruncateAt.END);
                card.addView(excerpt,new LinearLayout.LayoutParams(-1,dp(36)));
            }
            card.setLayoutParams(new AbsListView.LayoutParams(-1,height));
            card.setContentDescription(UiText.format(getContext(),"slot_number",entry.slot)+" · "+
                    (entry.exists?date+" "+entry.text:UiText.text(getContext(),"未保存")));
            return card;
        }
    };
    private TextView label(String value,int sp,int color){TextView text=new TextView(getContext());text.setText(UiText.text(getContext(),value));text.setTextSize(sp);text.setTextColor(color);text.setIncludeFontPadding(false);return text;}
    private GradientDrawable shape(int color,int radius){GradientDrawable shape=new GradientDrawable();shape.setColor(color);shape.setCornerRadius(dp(radius));return shape;}
    private int dp(float value){return Math.round(value*getContext().getResources().getDisplayMetrics().density);}
}
