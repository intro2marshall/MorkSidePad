package local.padside.touch;

import android.content.Context;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.text.InputFilter;
import android.text.TextUtils;
import android.view.*;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.widget.*;
import java.util.ArrayList;
import java.util.List;

import static local.padside.touch.TabletStyle.*;
import static local.padside.touch.TabletArt.Kind;

/** The home and settings pages contain no transport logic or secret pairing material. */
final class TabletHome extends FrameLayout {
    enum Event { SELECT, REMOVE, RENAME, PAIR, CANCEL_PAIR, AIRPLAY, STANDBY,
        TOUCH, RIPPLE, REFRESH, DISCONNECT, CONTINUE, ACCEPT_USB, REJECT_USB, RESET_TOUCH, GESTURES }
    interface Action { void send(Event event,String id,String value); }
    static final class Computer {
        final String id, name;
        Computer(String id,String name){this.id=id;this.name=name;}
    }
    private enum Page { HOME, ADD, USB, PAIR, WAIT, MANAGE, REMOVE, SETTINGS, RESET, LIVE, NEW_USB }
    private final Context c;
    private final Action actions;
    private final ArrayList<Computer> computers=new ArrayList<>();
    private String selected="", status="", detail="", usbLabel="";
    private boolean touch=true, ripple=true, high=true, compact, shortcuts;
    private Page page=Page.HOME;
    private Computer editing;
    private TextView note;
    private EditText name;
    private int shortEdge, leftInset,rightInset,topInset,bottomInset;
    private int outer, inner, bodyWidth, viewportWidth, viewportHeight;
    private ScrollView scroller;
    private LinearLayout column;

    TabletHome(Context context,Action actions) {
        super(context);c=context;this.actions=actions;
        setBackgroundColor(BG);setClickable(true);setSaveEnabled(false);
        setOnApplyWindowInsetsListener((view,insets)->{
            android.graphics.Insets safe=insets.getInsets(WindowInsets.Type.displayCutout() |
                WindowInsets.Type.ime() | WindowInsets.Type.navigationBars());
            if(leftInset!=safe.left||rightInset!=safe.right||topInset!=safe.top||bottomInset!=safe.bottom) {
                leftInset=safe.left;rightInset=safe.right;topInset=safe.top;bottomInset=safe.bottom;
                setPadding(leftInset,topInset,rightInset,bottomInset);
                if(scroller!=null&&name!=null&&name.hasFocus())post(()->{
                    if(scroller!=null&&name!=null) scroller.requestChildFocus(column,name);
                });
            }
            return insets;
        });
    }

    private int dp(float value){return TabletStyle.dp(c,value);}
    private void emit(Event event){actions.send(event,"","");}
    private void emit(Event event,String id,String value){actions.send(event,id,value);}
    boolean managing(){return page!=Page.HOME&&page!=Page.WAIT;}
    boolean pairingPage(){return page==Page.PAIR;}
    boolean editingSettings(){return page==Page.MANAGE||page==Page.REMOVE||page==Page.RESET||page==Page.SETTINGS;}
    boolean protectedPage(){return page==Page.ADD||page==Page.USB||page==Page.PAIR||page==Page.NEW_USB||editingSettings();}
    boolean isSessionPanel(){return page==Page.LIVE||page==Page.NEW_USB;}

    void values(List<Computer> peers,String activeId,boolean allowTouch,boolean animate,boolean highRefresh,String info){
        computers.clear();computers.addAll(peers);
        selected=activeId;touch=allowTouch;ripple=animate;high=highRefresh;detail=info;
        if(page==Page.MANAGE||page==Page.REMOVE||page==Page.PAIR) page=Page.HOME;
        refresh();
    }

    void connected(){status="";page=Page.LIVE;hideKeyboard();setVisibility(GONE);}
    void session(String summary,boolean available){
        shortcuts=available;detail=summary;status="";show(Page.LIVE);
    }
    void incomingUsb(String label){usbLabel=label;show(Page.NEW_USB);}
    void disconnected(String message){status=message;show(Page.HOME);}
    void waiting(String message){status=message;show(Page.WAIT);}
    void status(String message){
        if("等待已配对的 Mac 连接。".equals(message)&&page==Page.HOME)message="";
        status=message;
        if(note!=null){note.setText(message);note.setVisibility(message.isEmpty()?GONE:VISIBLE);}
    }
    void pairingEnded(){if(page==Page.PAIR)show(Page.HOME);}
    void resetHome(){status="";show(Page.HOME);}

    @Override protected void onMeasure(int widthSpec,int heightSpec) {
        int w=MeasureSpec.getSize(widthSpec),h=MeasureSpec.getSize(heightSpec);
        if(w>0&&h>0&&(w!=viewportWidth||h!=viewportHeight)){
            viewportWidth=w;viewportHeight=h;
            refresh();
        }
        super.onMeasure(widthSpec,heightSpec);
    }

    private void hideKeyboard(){
        if(name!=null) {
            InputMethodManager input=c.getSystemService(InputMethodManager.class);
            if(input!=null) input.hideSoftInputFromWindow(name.getWindowToken(),0);
            name.clearFocus();
        }
    }

    private void show(Page next) {
        hideKeyboard();
        if(next!=Page.WAIT&&next!=Page.HOME&&next!=Page.PAIR)status="";
        page=next;
        setVisibility(VISIBLE);
        refresh();
    }

    boolean back(){
        switch(page) {
            case HOME:return false;
            case LIVE:emit(Event.CONTINUE);return true;
            case NEW_USB:emit(Event.REJECT_USB);return true;
            case PAIR:emit(Event.CANCEL_PAIR);show(Page.ADD);return true;
            case REMOVE:show(Page.MANAGE);return true;
            case RESET:show(Page.SETTINGS);return true;
            case USB:show(Page.ADD);return true;
            case WAIT:emit(Event.DISCONNECT);return true;
            default:resetHome();return true;
        }
    }

    private void refresh(){
        if(viewportWidth<1||viewportHeight<1)return;
        int usable=Math.max(dp(200),viewportWidth-leftInset-rightInset);
        int widthDp=Math.round(usable/c.getResources().getDisplayMetrics().density);
        shortEdge=Math.round(Math.min(viewportWidth,viewportHeight)/c.getResources().getDisplayMetrics().density);
        compact=widthDp<640;
        outer=Math.max(dp(compact?14:24),Math.round(usable*(compact?.04f:.046f)));
        inner=Math.max(outer,Math.round(usable*(compact?.052f:.095f)));
        inner=Math.max(inner,(usable-dp(1000))/2);bodyWidth=usable-2*inner;
        String draft=page==Page.MANAGE&&name!=null?name.getText().toString():null;
        removeAllViews();note=null;name=null;
        scroller=new ScrollView(c);
        scroller.setFillViewport(true);scroller.setClipToPadding(false);
        scroller.setVerticalScrollBarEnabled(false);
        column=line(c,true);
        column.setPadding(0,dp(shortEdge<410?9:19),0,dp(26));
        scroller.addView(column,new ScrollView.LayoutParams(FULL,FIT));
        addView(scroller,new LayoutParams(FULL,FULL));
        setBackgroundColor(isSessionPanel()?0xf0191a1f:BG);
        if(page==Page.WAIT||page==Page.PAIR||page==Page.NEW_USB){waitingPage();return;}
        topBar();
        switch(page) {
            case HOME:home();break;
            case ADD:addComputer();break;
            case USB:usb();break;
            case SETTINGS:settings(false);break;
            case LIVE:settings(true);break;
            case MANAGE:manage(draft);break;
            case REMOVE:confirm(false);break;
            case RESET:confirm(true);break;
            default:break;
        }
    }

    private void section(View child,int top){
        LinearLayout.LayoutParams params=params(FULL,FIT);
        params.setMargins(inner,dp(top),inner,0);
        column.addView(child,params);
    }

    private TextView heading(String value) {
        TextView title=text(c,value,compact?26:31,TEXT,true);
        title.setAccessibilityHeading(true);title.setTypeface(Typeface.create(Typeface.DEFAULT,730,false));
        return title;
    }

    private void start(String title) {
        section(heading(title),compact||shortEdge<450?18:34);
    }

    private TabletArt art(Kind kind,int color){return new TabletArt(c,kind,color);}

    private LinearLayout command(Kind kind,String title,int color,OnClickListener listener) {
        LinearLayout item=line(c,false);
        item.setPadding(dp(9),0,dp(9),0);item.setMinimumHeight(dp(48));
        item.addView(art(kind,color),params(dp(20),dp(20)));
        TextView label=text(c,title,compact?15:17,color,true);
        label.setPadding(dp(9),0,0,0);item.addView(label,params(FIT,FIT));
        clickable(item,Color.TRANSPARENT,0,24,listener);
        item.setContentDescription(title);return item;
    }

    private void topBar(){
        LinearLayout bar=line(c,false);
        if(page==Page.HOME) {
            bar.addView(art(Kind.MARK,TEXT),params(dp(compact?42:58),dp(compact?23:30)));
            TextView label=text(c,"MorkSidePad",compact?17:19,TEXT,true);
            label.setPadding(dp(compact?6:12),0,0,0);
            label.setSingleLine(true);label.setEllipsize(TextUtils.TruncateAt.END);
            bar.addView(label,grow());
            bar.addView(command(Kind.SETTINGS,"设置",MUTED,v->show(Page.SETTINGS)));
        } else {
            bar.addView(command(Kind.BACK,page==Page.LIVE?"返回副屏":"返回",LINK,v->back()));
        }
        LinearLayout.LayoutParams params=params(FULL,FIT);
        params.setMargins(outer,0,outer,0);column.addView(bar,params);
    }

    private void message(int top){
        note=text(c,status,15,MUTED,false);
        note.setLineSpacing(dp(3),1.08f);
        note.setAccessibilityLiveRegion(ACCESSIBILITY_LIVE_REGION_POLITE);
        note.setVisibility(status.isEmpty()?GONE:VISIBLE);
        section(note,top);
    }

    private void home(){
        if(computers.isEmpty()){
            int top=compact?31:Math.max(30,Math.min(170,Math.round((shortEdge-480)*.32f+42)));
            section(heading("连接第一台电脑"),top);
            TextView body=text(c,"在同一 Wi-Fi 下配对，或用 USB 数据线连接。",17,MUTED,false);
            section(body,12);
            LinearLayout card=actionRow(Kind.MARK,"添加电脑","使用安装了 MorkSidePad 的 Mac",false,v->show(Page.ADD));
            section(card,compact?20:28);
        } else {
            LinearLayout heading=line(c,false);
            heading.addView(heading("选择电脑"),grow());
            heading.addView(command(Kind.ADD,"添加电脑",LINK,v->show(Page.ADD)));
            section(heading,compact||shortEdge<460?14:Math.min(68,Math.round(shortEdge*.084f)));
            LinearLayout card=line(c,true);
            card.setBackground(round(c,CARD,BORDER,20));
            int index=0;
            for(Computer peer:computers){
                if(index>0)separator(card);
                card.addView(computer(peer,index++),params(FULL,FIT));
            }
            section(card,compact?12:23);
        }
        LinearLayout air=actionRow(Kind.CAST,"接收 AirPlay","在 Mac 的「屏幕镜像」中选择这台平板，无需安装客户端。",true,v->emit(Event.AIRPLAY));
        section(air,20);
        if(computers.isEmpty()){
            TextView hint=text(c,"连接后，使用系统返回手势或返回键调出副屏控制。",14,MUTED,false);
            hint.setGravity(Gravity.CENTER);section(hint,compact?22:28);
        }
        message(16);
    }

    private void separator(LinearLayout card){
        View line=new View(c);line.setBackgroundColor(0x1cffffff);
        LinearLayout.LayoutParams p=params(FULL,Math.max(1,dp(.8f)));
        int side=page==Page.HOME&&!compact?121:18;
        p.setMargins(dp(side),0,dp(compact?18:26),0);card.addView(line,p);
    }

    private void lead(LinearLayout row,Kind kind) {
        FrameLayout box=new FrameLayout(c);
        boolean laptop=kind==Kind.LAPTOP_BLUE||kind==Kind.LAPTOP_VIOLET||kind==Kind.MARK;
        int width=laptop?(compact?49:73):(compact?29:36);
        int height=laptop?(compact?31:44):(compact?29:36);
        box.addView(art(kind,LINK),new LayoutParams(dp(width),dp(height),Gravity.CENTER));
        row.addView(box,params(dp(compact?60:118),dp(compact?40:64)));
    }

    private LinearLayout computer(Computer peer,int index){
        LinearLayout row=line(c,false);
        boolean squeeze=bodyWidth<dp(405)||getResources().getConfiguration().fontScale>1.35f&&compact;
        row.setPadding(dp(squeeze?14:2),dp(12),dp(compact?7:21),dp(12));
        row.setMinimumHeight(dp(compact?88:100));
        if(!squeeze)lead(row,(index%2)==0?Kind.LAPTOP_BLUE:Kind.LAPTOP_VIOLET);
        LinearLayout info=line(c,true);
        TextView title=text(c,peer.name,compact?17:21,TEXT,true);
        title.setSingleLine(true);title.setEllipsize(TextUtils.TruncateAt.END);
        info.addView(title,params(FULL,FIT));
        LinearLayout bottom=line(c,false);
        View sign=new View(c);sign.setBackground(round(c,peer.id.equals(selected)?GOOD:MUTED,0,5));
        bottom.addView(sign,params(dp(8),dp(8)));
        boolean duplicate=false;
        for(Computer other:computers) if(other!=peer && other.name.equals(peer.name)){duplicate=true;break;}
        String hint=peer.id.equals(selected)?"已选择  ·  Wi-Fi":"已配对  ·  Wi-Fi";
        if(duplicate)hint+="  ·  "+peer.id.substring(0,Math.min(6,peer.id.length()));
        TextView description=text(c,hint,compact?13:15,MUTED,false);
        description.setPadding(dp(8),0,0,0);
        bottom.addView(description,grow());below(info,bottom,FIT,5);row.addView(info,grow());
        Button connect=button(c,"连接",true,v->emit(Event.SELECT,peer.id,""));
        connect.setContentDescription("连接 "+peer.name);
        connect.setPadding(dp(10),dp(8),dp(10),dp(8));
        row.addView(connect,params(dp(compact?72:103),FIT));
        FrameLayout more=new FrameLayout(c);
        more.addView(art(Kind.MORE,MUTED),new LayoutParams(dp(23),dp(23),Gravity.CENTER));
        more.setContentDescription("管理 "+peer.name);
        clickable(more,0,0,24,v->{editing=peer;show(Page.MANAGE);});
        LinearLayout.LayoutParams end=params(dp(48),dp(48));end.leftMargin=dp(compact?1:11);row.addView(more,end);
        return row;
    }

    private LinearLayout actionRow(Kind kind,String title,String sub,boolean air,OnClickListener listener) {
        LinearLayout row=line(c,false);
        row.setPadding(dp(2),dp(17),dp(compact?13:34),dp(17));
        row.setMinimumHeight(dp(compact?98:Math.max(102,Math.min(134,Math.round(shortEdge*.17f)))));
        lead(row,kind);
        LinearLayout info=line(c,true);
        info.addView(text(c,title,compact?18:20,TEXT,true),params(FULL,FIT));
        TextView note=text(c,sub,compact?14:15,air?0xffbbcbdd:MUTED,false);
        note.setLineSpacing(dp(2),1.08f);below(info,note,FIT,6);
        row.addView(info,grow());row.addView(art(Kind.NEXT,MUTED),params(dp(21),dp(21)));
        clickable(row,air?AIR:CARD,air?0x3f69b3ff:BORDER,20,listener);
        row.setContentDescription(title+"。"+sub);return row;
    }

    private TextView info(String value) {
        TextView body=text(c,value,16,MUTED,false);body.setLineSpacing(dp(4),1.1f);return body;
    }

    private void addComputer(){
        start("添加电脑");
        section(info("打开 Mac 上的 MorkSidePad，选择连接方式。"),10);
        section(actionRow(Kind.ADD,"无线配对","连接同一 Wi-Fi，在两台设备上核对配对码。",true,v->{
            status="正在准备无线配对…";show(Page.PAIR);emit(Event.PAIR);
        }),22);
        section(actionRow(Kind.MARK,"通过 USB 连接","在 Mac 端打开 USB 连接开关，即可添加或更新无线配对。",false,v->show(Page.USB)),16);
        message(15);
    }

    private void usb(){
        start("通过 USB 连接");
        section(info("1. 用支持数据传输的 USB 线连接 Mac 和平板。\n\n2. 如果是第一次连接，请在平板的「开发者选项」开启 USB 调试，仅允许你信任的电脑。\n\n3. 打开 Mac 上的 MorkSidePad 并连接副屏。要记住这台电脑，请在「连接」页完成无线配对。"),22);
        section(button(c,"返回设备首页",false,v->resetHome()),28);
        message(10);
    }

    private void waitingPage() {
        column.setGravity(Gravity.CENTER);
        TabletArt brand=art(Kind.MARK,TEXT);
        column.addView(brand,params(dp(compact?102:136),dp(compact?50:68)));
        String title=page==Page.PAIR?"无线配对":page==Page.NEW_USB?"切换到 USB？":"MorkSidePad";
        TextView heading=heading(title);
        heading.setGravity(Gravity.CENTER);
        section(heading,22);
        if(page==Page.NEW_USB)status=usbLabel;
        message(18);note.setGravity(Gravity.CENTER);note.setTextSize(compact?16:18);
        LinearLayout actions=line(c,compact);actions.setGravity(Gravity.CENTER);
        if(page==Page.NEW_USB) {
            actions.addView(button(c,"保留当前选择",true,v->emit(Event.REJECT_USB)),params(compact?FULL:FIT,FIT));
            Button yes=button(c,"切换到 USB",false,v->emit(Event.ACCEPT_USB));
            LinearLayout.LayoutParams params=params(compact?FULL:FIT,FIT);
            if(compact)params.topMargin=dp(12);else params.leftMargin=dp(16);actions.addView(yes,params);
        } else {
            actions.addView(button(c,page==Page.PAIR?"取消配对":"返回设备首页",false,v->back()),params(compact?FULL:FIT,FIT));
        }
        section(actions,36);
    }

    private void manage(String draft) {
        if(editing==null){resetHome();return;}
        start("管理电脑");
        section(info("设备标识    "+editing.id),9);
        name=new EditText(c);name.setTextColor(TEXT);name.setTextSize(18);
        name.setSingleLine(true);name.setSelectAllOnFocus(true);name.setSaveEnabled(false);
        name.setFilters(new InputFilter[]{new InputFilter.LengthFilter(32)});
        name.setBackground(round(c,CARD,BORDER,14));
        name.setPadding(dp(18),dp(17),dp(18),dp(17));
        name.setHint("电脑名称");name.setHintTextColor(MUTED);name.setText(draft==null?editing.name:draft);
        name.setImeOptions(EditorInfo.IME_ACTION_DONE|EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
        name.setOnEditorActionListener((v,id,event)->{if(id==EditorInfo.IME_ACTION_DONE){saveName();return true;}return false;});
        section(name,24);
        section(button(c,"保存名称",true,v->saveName()),18);
        Button remove=button(c,"移除无线配对",false,v->show(Page.REMOVE));remove.setTextColor(RED);section(remove,15);
        message(14);
    }

    private void saveName(){
        if(editing==null||name==null)return;
        String value=name.getText().toString().trim();
        if(value.isEmpty()){status("请输入电脑名称。");return;}
        hideKeyboard();emit(Event.RENAME,editing.id,value);
    }

    private void confirm(boolean reset){
        start(reset?"清除直触记录？":"移除无线配对？");
        section(info(reset?"下次使用 USB 系统直触时，需在平板上重新确认。系统蓝牙配对会保留。":
            "仅移除「"+editing.name+"」的 MorkSidePad 无线配对。蓝牙和 AirPlay 配对单独管理。"),18);
        Button remove=button(c,reset?"清除直触记录":"移除配对",false,v->{
            if(reset){emit(Event.RESET_TOUCH);show(Page.SETTINGS);}
            else emit(Event.REMOVE,editing.id,"");
        });
        remove.setTextColor(RED);section(remove,26);
        section(button(c,"取消",true,v->back()),12);
    }

    private void toggle(LinearLayout card,String title,String help,boolean current,Event event) {
        LinearLayout row=line(c,false);
        row.setPadding(dp(19),dp(16),dp(20),dp(16));
        LinearLayout copy=line(c,true);
        copy.addView(text(c,title,17,TEXT,true),params(FULL,FIT));
        below(copy,text(c,help,14,MUTED,false),FIT,5);row.addView(copy,grow());
        Switch control=new Switch(c);control.setChecked(current);control.setSaveEnabled(false);
        control.setContentDescription(title);control.setFilterTouchesWhenObscured(true);
        control.setMinHeight(dp(48));control.setSplitTrack(false);control.setShowText(false);
        int[][] states={{android.R.attr.state_checked},{}};
        android.content.res.ColorStateList shades=new android.content.res.ColorStateList(states,new int[]{BLUE,0xff5c606a});
        GradientDrawable rail=round(c,BLUE,0,15);
        rail.setColor(shades);rail.setSize(dp(46),dp(26));
        control.setTrackDrawable(rail);control.setTrackTintList(shades);
        GradientDrawable thumb=round(c,Color.WHITE,0,14);
        thumb.setSize(dp(22),dp(22));
        control.setThumbDrawable(new android.graphics.drawable.InsetDrawable(thumb,dp(2)));
        control.setThumbTintList(android.content.res.ColorStateList.valueOf(Color.WHITE));
        control.setSwitchMinWidth(dp(48));
        control.setOnCheckedChangeListener((v,checked)->{
            if(event==Event.TOUCH)touch=checked;
            if(event==Event.RIPPLE)ripple=checked;
            if(event==Event.REFRESH)high=checked;
            emit(event,"",Boolean.toString(checked));
        });
        row.addView(control,params(FIT,FIT));
        clickable(row,0,0,18,v->control.toggle());
        card.addView(row,params(FULL,FIT));
    }

    private void settings(boolean session) {
        start(session?"副屏控制":"设置");
        if(!detail.isEmpty())section(info(detail),10);
        LinearLayout card=line(c,true);
        card.setBackground(round(c,CARD,BORDER,18));section(card,20);
        toggle(card,"允许触控","关闭后仅显示画面。系统直触需要蓝牙和 Mac 端验证。",touch,Event.TOUCH);
        separator(card);
        toggle(card,"点按反馈","在指尖显示短暂的触摸圆环。",ripple,Event.RIPPLE);
        if(!session) {
            separator(card);
            toggle(card,"允许高刷新率","USB 和无线副屏按设备能力协商，关闭后最高 60 fps。AirPlay 由 Mac 系统决定。",high,Event.REFRESH);
            section(button(c,"AirPlay 与后台接收",false,v->emit(Event.STANDBY)),18);
            section(button(c,"清除直触记录…",false,v->show(Page.RESET)),12);
        } else {
            section(button(c,"继续使用",true,v->emit(Event.CONTINUE)),18);
            if(shortcuts&&touch)section(button(c,"平板手势与检测",false,v->emit(Event.GESTURES)),12);
            section(button(c,"断开并选择电脑",false,v->emit(Event.DISCONNECT)),12);
        }
        message(12);
    }
}
