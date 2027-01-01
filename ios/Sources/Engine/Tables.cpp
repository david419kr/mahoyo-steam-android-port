#include "include/Engine.h"
#include "asset_codecs.h"
#include "bitmap_geometry.h"
#include <algorithm>
#include <array>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <map>
#include <set>
#include <sstream>
#include <vector>

// Data-only reader for the two SHA-256-verified Steam files. No Windows
// executable is loaded. The port uses static data sections and a TEXT resource.
namespace {
namespace fs=std::filesystem;
using namespace std;
using mahoyo::bitmap_geometry::Steam11PE;
void valid(bool ok) { if (!ok) throw runtime_error("Unexpected table format"); }
ofstream output(const fs::path &dir,const string &name) {
    ofstream f;
    f.exceptions(ios::badbit|ios::failbit);
    f.open(dir/name,ios::binary);
    return f;
}
struct Tables {
    struct Region { unsigned base,length,offset; };
    vector<unsigned char> data;
    vector<Region> regions;
    unsigned resource;
    uint64_t raw(size_t at,unsigned n)const {
        valid(n<=8 && at<=data.size() && n<=data.size()-at);
        uint64_t v=0;
        for(unsigned i=0;i<n;i++) v|=uint64_t(data[at+i])<<(8*i);
        return v;
    }
    explicit Tables(const fs::path &file) {
        auto n=fs::file_size(file);
        valid(n>=128 && n<64*1024*1024);
        data.resize(n);
        ifstream in(file,ios::binary);
        valid(bool(in.read(reinterpret_cast<char*>(data.data()),n)));
        size_t pe=raw(60,4);
        valid(raw(pe,4)==0x4550 && raw(pe+24,2)==0x20b);
        resource=unsigned(raw(pe+24+112+16,4));
        size_t table=pe+24+raw(pe+20,2), count=raw(pe+6,2);
        valid(count>0 && count<=96);
        for(size_t i=0;i<count;++i) {
            auto row=table+40*i;
            regions.push_back({unsigned(raw(row+12,4)),unsigned(raw(row+16,4)),unsigned(raw(row+20,4))});
        }
    }
    size_t pos(uint64_t at,size_t size)const {
        for(auto r:regions) {
            if(at>=r.base && at-r.base<=r.length && size<=r.length-(at-r.base)) {
                auto off=r.offset+(at-r.base);
                valid(off<=data.size() && size<=data.size()-off);
                return off;
            }
        }
        throw runtime_error("Invalid data offset");
    }
    uint64_t u(uint64_t at,int n=4)const { return raw(pos(at,n),n); }
    int s(uint64_t at,int n=4)const { return n==2?int(int16_t(u(at,2))):int(int32_t(u(at,4))); }
    string name(uint64_t ptr,bool wide=false)const {
        valid(ptr>=0x140000000ULL && ptr<0x140600000ULL);
        string result;
        for(size_t i=0;i<256;++i) {
            auto c=u(ptr-0x140000000ULL+i*(wide?2:1),wide?2:1);
            if(!c) return result;
            valid(c<128 && (isalnum(int(c)) || c=='_' || c=='.' || c=='-'));
            result+=char(tolower(int(c)));
        }
        throw runtime_error("Invalid table string");
    }
    unsigned child(unsigned directory,const string &wanted)const {
        size_t at=resource+directory;
        auto count=u(at+12,2)+u(at+14,2);
        valid(count<=4096);
        for(unsigned i=0;i<count;i++) {
            auto item=at+16+i*8;
            auto id=u(item);
            string key;
            if(id>>31) {
                auto addr=resource+(id&0x7fffffff);
                auto length=u(addr,2);
                valid(length<=256);
                for(size_t j=0;j<length;j++) key+=char(u(addr+2+j*2,2));
            } else key=to_string(id);
            if(wanted.empty()||key==wanted) return unsigned(u(item+4)&0x7fffffff);
        }
        throw runtime_error("Missing menu");
    }
    map<string,vector<string>> messages()const {
        auto leaf=resource+child(child(child(0,"TEXT"),"5"),"");
        size_t size=u(leaf+4);
        valid(size>0 && size<=4*1024*1024);
        auto decoded=mahoyo::assets::decodeLenzu({data.data()+pos(u(leaf),size),size});
        string text(decoded.begin(),decoded.end());
        if(text.rfind("\xef\xbb\xbf",0)==0) text.erase(0,3);
        text+='\n';
        map<string,vector<string>> rows;
        vector<string> row;
        string field;
        bool quotedField=false;
        for(size_t i=0;i<text.size();i++) {
            char c=text[i];
            if(c=='"') {
                if(quotedField && i+1<text.size() && text[i+1]=='"'){++i;field+='"';}
                else quotedField=!quotedField;
            } else if(!quotedField && (c==','||c=='\r'||c=='\n')) {
                row.push_back(field);field.clear();
                if(c==',') continue;
                if(row.size()!=1||!row[0].empty()) {
                    valid(row.size()==6 && row[0].rfind("SYSMES_",0)==0 && rows.emplace(row[0],row).second);
                }
                row.clear();
            } else field+=c;
        }
        valid(!quotedField && rows.size()==380);
        return rows;
    }
};
struct Rules {
    map<int,int> loops;
    map<pair<int,int>,string> gates;
    struct Story { int id,group,chapter,read,a,b,c; string flags,preview,target; };
    vector<Story> stories;
    explicit Rules(const fs::path &path) {
        ifstream in(path);
        char tag;
        while(in>>tag) {
            if(tag=='L'){int i,n;valid(bool(in>>i>>n));loops[i]=n;}
            else if(tag=='G'){int slot,index;string flags;valid(bool(in>>slot>>index>>flags));gates[{slot,index}]=flags;}
            else if(tag=='A') {
                Story r;
                valid(bool(in>>r.id>>r.group>>r.chapter>>r.read>>r.flags>>r.preview>>r.target>>r.a>>r.b>>r.c));
                stories.push_back(r);
            } else throw runtime_error("Unexpected rule");
        }
        valid(stories.size()==73 && !loops.empty() && !gates.empty());
    }
};

void layouts(const Tables &t,const fs::path &meta) {
    struct Layout { string base,alias; int w,h,x,y; bool legacy; };
    map<string,Layout> list;
    for(int i=0;i<10856;++i) {
        auto at=0x2f5308+i*72;
        auto a=t.u(at,8),b=t.u(at+8,8);
        if(!a&&!b) continue;
        auto primary=t.name(a),alias=b?t.name(b):"-";
        list[b?alias:primary]={primary,alias,int(t.u(at+36,2)),int(t.u(at+38,2)),t.s(at+44),t.s(at+48),i<=2490||(i>=6819&&i<=10820)};
    }
    valid(list.size()==10821);
    auto pairs=output(meta,"pairs.tsv"), legacy=output(meta,"image-layout.tsv"), origins=output(meta,"image-origins.tsv");
    auto exact=output(meta,"native-exact-layouts.tsv");
    exact<<"WOHEXACTLAYOUTS1 "<<Steam11PE<<" 10821\n";
    ostringstream body;
    for(auto &[name,l]:list) {
        valid(name.size()>4 && l.w>0 && l.h>0);
        string stem=name.substr(0,name.size()-4);
        body<<name<<'\n';
        exact<<stem<<' '<<l.w<<' '<<l.h<<' '<<l.x<<' '<<l.y<<'\n';
        pairs<<name<<' '<<l.base<<' '<<l.alias<<'\n';
        if(l.legacy) {
            legacy<<stem<<'\t'<<l.w<<'\t'<<l.h<<'\n';
            origins<<stem<<'\t'<<l.x<<'\t'<<l.y<<'\n';
        }
    }
    uint64_t hash=0xcbf29ce484222325ULL;
    auto names=body.str();
    for(unsigned char c:names) hash=(hash^c)*0x100000001b3ULL;
    output(meta,"native-image-resources.tsv")<<"WOH_NATIVE_IMAGES1 10821 "<<hex<<setfill('0')<<setw(16)<<hash<<'\n'<<names;
}
void effects(const Tables &t,const fs::path &meta,Rules &rules) {
    auto frames=output(meta,"effects.tsv"), windows=output(meta,"effects-window.tsv"), properties=output(meta,"effects-properties.tsv");
    vector<int> starts;
    for(int i=0;i<28141;i++) if(t.u(0x3c68a0+64*i)==0) starts.push_back(i);
    valid(starts.size()==8372 && starts[0]==0);
    starts.push_back(28141);
    for(int id=1;id<=8372;++id) {
        if(id==5714) continue;
        int start=starts[id-1],end=starts[id];
        auto duration=t.u(0x3c68a0+64*(end-1));
        auto descriptor=t.u(0x26cae0+id*8,8);
        for(int j=start;j<end;++j) {
            auto at=0x3c68a0+64*j;
            frames<<id<<'\t'<<t.u(at);
            for(int off:{8,10,12,24,26,20,4,6}) frames<<'\t'<<t.s(at+off,off==20?4:2);
            frames<<'\t'<<rules.loops[id]<<'\t'<<duration<<'\n';
            for(auto stream:{&windows,&properties}) *stream<<id<<'\t'<<(j-start)<<'\t'<<j<<"\t0x"<<hex<<descriptor<<dec;
            for(int off=28;off<=38;off+=2) windows<<'\t'<<t.s(at+off,2);
            windows<<'\n';
            properties<<'\t'<<t.s(at+14,2)<<'\t'<<t.s(at+16,2);
            for(int off=40;off<=60;off+=2) properties<<'\t'<<t.s(at+off,2);
            properties<<'\n';
        }
    }
}
void menus(const Tables &t,const Tables &current,const fs::path &meta,Rules &rules) {
    auto messages=current.messages();
    auto labels=output(meta,"language-messages.tsv");
    labels<<"WOHMESSAGES1\n";
    const char* languages[]={"ja","en","zh-Hans","zh-Hant","ko"};
    for(const auto &[key,row]:messages)
        for(int i=0;i<5;i++) labels<<key<<' '<<languages[i]<<' '<<quoted(row[i+1])<<'\n';
    auto archive=output(meta,"archive-catalog.tsv");
    archive<<"WOHARCHIVE1 "<<Steam11PE<<" 73 20\n";
    const char* headers[]={"010","015","020","030","040","050","055","060","070","080","085","090","extra","100","110","120","130","extra","extra","130"};
    for(int i=0;i<20;i++) archive<<"G "<<i<<" \"archive_"<<headers[i]<<"_ja.cbg\"\n";
    for(auto &r:rules.stories) {
        ostringstream key;
        key<<"SYSMES_ARCHIVE_"<<setw(3)<<setfill('0')<<r.id-1;
        archive<<"E "<<r.id<<' '<<r.group<<' '<<r.chapter<<' '<<r.read<<' '<<r.flags<<' '<<quoted(messages.at(key.str()).at(1))
               <<' '<<quoted(r.preview)<<' '<<quoted(r.target)<<' '<<r.a<<' '<<r.b<<' '<<r.c<<'\n';
    }
    auto music=output(meta,"music-map.tsv"),masks=output(meta,"mask-map.tsv"),choices=output(meta,"wik-choice-layout.tsv");
    for(int i=0;i<66;i++) if(auto p=t.u(0x5806d0+i*8,8)) music<<i<<'\t'<<t.name(p,true)<<'\n';
    for(int i=1;i<15;i++) masks<<i<<'\t'<<t.name(t.u(0x5805e0+i*8,8),true)<<'\n';
    choices<<"# WIKCHOICELAYOUT1 canvas=1920x1080 units=parent-canvas-pixels sourceUnits=source-pixels initialFocus=-1 monoState=0 colorState=1\n";
    for(int i=0;i<14;i++) {
        auto at=0x2846a0+i*20;
        string id=i<10?"0"+to_string(i):to_string(i);
        choices<<i<<"\twik_sel"<<id<<"_mono.mzp\twik_sel"<<id<<".mzp";
        for(int off=0;off<=16;off+=4) choices<<'\t'<<t.s(at+off);
        choices<<"\t1\t1\t0\t0\t"<<t.s(at+8)<<'\t'<<t.s(at+12)<<'\n';
    }
    auto album=output(meta,"music-catalog.tsv"), cp=output(meta,"checkpoint-map.tsv");
    album<<"WOHMUSIC1 "<<Steam11PE<<" 56\n";
    for(int i=0;i<56;i++) {
        auto at=0x57f620+i*56;
        int id=t.s(at),atlas=t.s(at+4);
        valid(id>0 && id<=65 && atlas>=9 && atlas<=11);
        album<<"M "<<i<<' '<<id<<' '<<id+256<<' '<<quoted(t.name(t.u(0x5806d0+id*8,8),true))
             <<" \"mu_text"<<atlas-8<<"_select_ja.cbg\" "<<t.s(at+20)<<' '<<t.s(at+24)<<" 528 72\n";
    }
    cp<<"WOHCHECKPOINT1 "<<Steam11PE<<" 13\n";
    for(int i=1;i<=13;i++) cp<<"C "<<i<<' '<<quoted(t.name(t.u(0x580660+i*8,8),true))<<'\n';
    auto gallery=output(meta,"gallery-catalog.tsv");
    gallery<<"WOHGALLERY1 "<<Steam11PE<<" 401 1314\n";
    for(int i=0;i<420;i++) {
        auto base=t.u(0x3c5220+i*8,8);
        valid(base>=0x140000000ULL && base<0x140600000ULL);
        ostringstream variants;
        int j=0;
        for(;j<37;j++) {
            auto p=t.u(base-0x140000000ULL+j*56,8);
            if(!p) break;
            auto match=rules.gates.find({i,j});
            variants<<"V "<<i<<' '<<j<<' '<<quoted(t.name(p))<<' '<<(match==rules.gates.end()?"-":match->second)<<'\n';
        }
        if(j) gallery<<"G "<<i<<' '<<j<<'\n'<<variants.str();
    }
    for(int mode=3;mode<=82;mode++) {
        if(mode>=4&&mode<=7) continue;
        auto palette=output(meta,"color"+to_string(mode)+"-rgb.bin");
        auto pos=t.pos(0x3b4040+mode*768,768);
        for(int k=0;k<256;++k) for(int channel=0;channel<3;channel++) palette.put(char(t.data[pos+channel*256+k]));
    }
}
}
int mh_prepare_tables(const char *previous,const char *current,const char *engine,const char *mapping) {
    int stage=1;
    try {
        const auto meta=fs::u8path(engine)/"meta";
        fs::create_directories(meta);
        Rules rules(fs::u8path(mapping));
        Tables t(fs::u8path(previous)), now(fs::u8path(current));
        stage=2;layouts(t,meta);
        stage=3;effects(t,meta,rules);
        stage=4;menus(t,now,meta,rules);
        return 0;
    } catch (...) { return stage; }
}
