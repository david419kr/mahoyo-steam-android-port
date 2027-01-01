#include "include/Cloud.h"
#include "CloudCodec.h"
#include "save_store.h"
#include <array>
#include <chrono>
#include <cmath>
#include <ctime>
#include <iomanip>
#include <map>
#include <sstream>
using namespace cloud;
namespace {
using mahoyo::save::Document;
constexpr int pixels=248*140*3, body=512+pixels;
std::string lower(std::string s) {
    for(auto &c:s) if(c>='A' && c<='Z') c+=32;
    return s;
}
void nameOK(const std::string &s,const std::string &suffix) {
    check(s.size()>suffix.size() && s.size()<=120 && s.find("..")==std::string::npos &&
          s.find_first_not_of("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_+.-")==std::string::npos &&
          lower(s.substr(s.size()-suffix.size()))==suffix);
}
std::tm utc(time_t t) {
    std::tm tm{};
#ifdef _WIN32
    check(!gmtime_s(&tm,&t));
#else
    check(gmtime_r(&t,&tm)!=nullptr);
#endif
    return tm;
}
struct Position {
    std::string module;
    int pc,text,section,page;
    int64_t millis;
    Bytes vm;
    explicit Position(const Bytes &data) {
        Reader r{data};
        check(data.size()>=body+520 && r.at(0)==65536);
        module=r.field(284,128);nameOK(module,".chs");
        check(module.find_first_of("+-")==std::string::npos && module.find('.')==module.size()-4);
        auto id=r.field(24,256);
        check(id.empty()||(id.size()==7 && id[0]=='$' && id.find_first_not_of("0123456789",1)==std::string::npos));
        text=id.empty()?-1:std::stoi(id.substr(1));
        pc=int(r.at(412));section=int(r.at(416));page=int(r.at(420));
        check(pc>=48 && pc%4==0 && section>=0 && section<249);
        r.p=body;
        auto state=latest(r.block());
        auto second=r.block();check(r.left()==512);
        if(!second.empty()) unpack(second);
        Reader record{state,4};
        vm=record.block();Reader v{vm};
        check(vm.size()>=79308 && int(v.at(4104))==pc && lower(v.field(79140,128))==lower(module) && v.at(69652)==1280);
        for(int i=0;i<3;i++) record.block();
        check(record.left()==0);
        std::tm date{};
        date.tm_year=int(r.at(4,2))-1900;date.tm_mon=int(r.at(6,2))-1;date.tm_mday=r.at(10,2);
        date.tm_hour=r.at(12,2);date.tm_min=r.at(14,2);date.tm_sec=r.at(16,2);
        auto original=date;
#ifdef _WIN32
        auto seconds=_mkgmtime(&date);
#else
        auto seconds=timegm(&date);
#endif
        check(seconds>=0 && date.tm_year==original.tm_year && date.tm_mon==original.tm_mon && date.tm_mday==original.tm_mday &&
              date.tm_hour==original.tm_hour && date.tm_min==original.tm_min && date.tm_sec==original.tm_sec && r.at(18,2)<1000);
        millis=int64_t(seconds)*1000+r.at(18,2);
    }
};
std::string textKey(int text) {
    if(text<0) return "";
    std::ostringstream out;out<<'$'<<std::setw(6)<<std::setfill('0')<<text;
    return out.str();
}
Bytes machine(const Document &doc,const std::string &module,int pc,int text) {
    Reader in{doc.vm};
    check(in.left()>=44 && !std::memcmp(doc.vm.data(),"WOHVM002",8));
    check(pc>=48 && in.at(8)==uint32_t(pc)+4 && in.at(12)==0);
    auto top=in.at(16),line=in.at(20);
    in.p=44;in.block();in.block();
    auto script=in.block(), locals=in.block(),strings=in.block();
    in.block();
    auto active=in.block(4),stack=in.block(4),vars=in.block(4);
    in.block(4);auto flags=in.block();in.block();
    check(in.next()==1);
    auto name=in.block();
    check(lower(std::string(name.begin(),name.end()))==lower(module));
    check(in.next()==0 && in.next()==script.size() && in.next()==48 && in.next()==0 && in.next()==0);
    check(locals.size()==65536 && strings.size()==4096 && stack.size()==4096 && vars.size()==5120 && flags.size()==2048);
    auto depth=active.size()/4+(text>=0?5:1);
    check(depth<=1024 && Reader{script}.at(pc)==(text>=0?0x140:0x13c));
    std::copy(active.begin(),active.end(),stack.begin());
    if(text>=0) {
        auto ptr=Reader{stack}.at(4*(depth-1));
        check(ptr<=script.size()-8 && Reader{script}.field(ptr,script.size()-ptr).find(textKey(text))!=std::string::npos);
    }
    Writer out;
    out.number(1024);out.raw(stack);out.number(uint32_t(depth));out.number(pc);
    out.block(locals);out.number(top);out.number(1280);out.raw(vars);out.number(2048);
    Bytes bits(256);
    for(size_t i=0;i<flags.size();i++) if(flags[i]) bits[i/8]|=1u<<(i%8);
    out.raw(bits);out.number(16);out.raw(strings);out.number(1);
    check(out.b.size()==79140);out.name(module);
    out.b.resize(79308);out.put(79276,48);out.put(79296,line);
    return std::move(out.b);
}
int rounded(double v) {
    check(std::isfinite(v) && std::abs(v)<=16777216);
    return int(std::floor(v+0.5));
}
using Fields=std::array<std::string,31>;
void layer(Writer &out,const mahoyo::save::Layer &l,const Fields &f,int matrix) {
    auto num=[&](int i){double d=std::stod(f[i]);check(std::isfinite(d)&&std::abs(d)<=16777216);return d;};
    auto integer=[&](int i){return int(std::stoll(f[i]));};
    check(f[6].size()>=2 && f[6].front()=='"' && f[6].back()=='"');
    auto name=f[6].substr(1,f[6].size()-2);
    if(name.empty()) name=l.image;
    if(name.empty()) {out.byte(0);return;}
    nameOK(name,".mzp");
    out.byte(1);out.byte(0);out.name(name);
    auto ox=num(26)/3,oy=num(27)/3,u=num(28),sx=num(29),sy=num(30),px=num(2),py=num(3);
    auto originX=u*sx==0?-ox:l.w*px/(3*u*sx),originY=u*sy==0?-oy:l.h*py/(3*u*sy);
    int decimal=integer(15),rgb=integer(11);
    for(int i:{0,decimal%10,decimal/10,0,0,256,integer(9),integer(12),integer(10),(rgb>>16)&255,(rgb>>8)&255,rgb&255}) out.number(i);
    out.real((l.x+l.w*px)/3-ox-originX);out.real((l.y+l.h*py)/3-oy-originY);
    out.real(ox);out.real(oy);
    for(int i:{16,17,18}) out.number(integer(i));
    out.number(rounded(originX));out.number(rounded(originY));
    out.real(u);out.real(sx);out.real(sy);out.number(matrix);out.real(num(1));
    out.number(rounded(std::clamp(l.alpha,0.,1.)*65536));out.number(l.z);
    out.number(integer(7));out.number(integer(8));
    auto parent=integer(25);check(parent>=-1&&parent<64);
    out.number(parent);out.number(0);
    for(int i=19;i<=22;i++) out.number(integer(i));
    out.number(integer(24));out.byte(integer(23)==0?0:1);out.number(integer(23));
    out.number(integer(13));out.number(integer(14));
}

Bytes graphics(const Document &doc,int &mode) {
    std::istringstream host(std::string(doc.hostExtra.begin(),doc.hostExtra.end()));
    std::string line;
    check(bool(std::getline(host,line)) && line.rfind("WOHHOST",0)==0 && std::stoi(line.substr(7))>=12 && std::stoi(line.substr(7))<=23);
    check(bool(std::getline(host,line)) && std::stoul(line)==doc.layers.size() && doc.layers.size()<=64);
    std::map<int,Fields> fields;
    std::map<int,int> matrix;
    std::map<std::string,int> pans;
    bool visible=true;
    for(size_t i=0;i<doc.layers.size();++i) {
        check(bool(std::getline(host,line)));std::istringstream row(line);
        Fields f;
        for(auto &v:f) check(bool(row>>v));
        std::string extra;check(!(row>>extra));
        int id=std::stoi(f[0]);check(id>=0 && id<64 && fields.emplace(id,f).second);
    }
    while(std::getline(host,line)) {
        std::istringstream row(line);std::string tag;row>>tag;
        if(tag=="WINDOWFADE2") {int flag,junk;check(bool(row>>flag>>junk>>mode));visible=flag==1;check(mode==0||mode==1);}
        if(tag=="GEOMETRYMODES1" || tag=="AUDIOPAN1") {
            size_t n;check(bool(row>>n)&&n<=128);
            for(size_t i=0;i<n;++i) {
                check(bool(std::getline(host,line)));std::istringstream record(line);
                if(tag=="GEOMETRYMODES1"){int id,m;check(bool(record>>id>>m));matrix[id]=m;}
                else {std::string key;double pan;check(bool(record>>std::quoted(key)>>pan));pans[key]=rounded(std::clamp(pan,0.,128.));}
            }
        }
    }
    Writer out;
    auto window=[&]{out.byte(1);out.byte(visible);out.byte(mode);out.byte(1);out.number(2);out.zeros(20);};
    out.byte(1);out.zeros(11);out.number(64);
    for(int id=0;id<64;++id) {
        auto l=std::find_if(doc.layers.begin(),doc.layers.end(),[id](const auto &v){return v.id==id;});
        if(l==doc.layers.end()) out.byte(0);
        else layer(out,*l,fields.at(id),matrix[id]);
    }
    window();out.byte(0);
    for(int i=0;i<7;i++){out.number(65);out.zeros(65);}
    out.number(64);out.zeros(64);out.number(0);out.byte(1);
    window();out.byte(0);out.number(64);out.zeros(64);out.byte(0);
    auto channels=[&](std::string kind,int count) {
        out.number(count);
        for(int i=0;i<count;i++) {
            std::string key=kind=="se"?kind+std::to_string(i):i==0?kind:"";
            auto a=std::find_if(doc.audio.rbegin(),doc.audio.rend(),[&](const auto &v){return v.channel==key;});
            if(a==doc.audio.rend()){out.byte(0);continue;}
            nameOK(a->name,".hw");out.byte(1);out.name(a->name);
            if(kind=="voice")out.number(0);else out.byte(0);
            out.number(rounded(100*std::clamp(a->volume,0.,1.)));
            out.number(pans.count(key)?pans[key]:64);out.number(a->loop);
        }
        out.number(count);out.zeros(count);
    };
    channels("bgm",2);channels("se",20);channels("voice",1);out.number(0);
    return std::move(out.b);
}
}

const char *mh_slot_info(const char *source) {
    static thread_local std::string result;
    try {
        Position s(readFile(fs::u8path(source)));
        std::ostringstream out;
        out<<"{\"module\":"<<std::quoted(s.module)<<",\"pc\":"<<s.pc<<",\"text\":"<<s.text<<",\"section\":"<<s.section
           <<",\"page\":"<<s.page<<",\"millis\":"<<s.millis<<",\"context\":\"";
        for(int i:{23,24,26,500,459}) out<<' '<<int32_t(Reader{s.vm}.at(69656+4*i));
        out<<"\"}";result=out.str();return result.c_str();
    } catch(...) {return nullptr;}
}
int mh_slot_matches(const char *source,const char *pcFile,int64_t millis) {
    try {
        Position s(readFile(fs::u8path(pcFile)));
        return s.millis==millis && machine(mahoyo::save::read(fs::u8path(source)),s.module,s.pc,s.text)==s.vm;
    } catch(...) {return 0;}
}
int mh_slot_export(const char *source,const char *destination,const char *module,int pc,int text,int section,int page,int64_t millis,const uint8_t *bgr) {
    try {
        std::string name(module);nameOK(name,".chs");check(millis>0 && bgr);
        auto doc=mahoyo::save::read(fs::u8path(source));
        auto vm=machine(doc,name,pc,text);
        int mode=0;
        auto scene=graphics(doc,mode);
        Writer state;state.number(1);state.block(vm);state.block(scene);
        state.block({1,0,0,0,0,uint8_t(mode)});state.block({1,0,0,0,0,0});
        auto data=checkpoint(state.b,millis%1000);
        auto date=utc(time_t(millis/1000));
        Writer out;out.number(65536);
        for(int n:{date.tm_year+1900,date.tm_mon+1,date.tm_wday,date.tm_mday,date.tm_hour,date.tm_min,date.tm_sec,int(millis%1000)}) out.put(out.b.size(),n,2);
        out.number(Reader{vm}.at(69656+4*23));out.name(textKey(text));out.put(280,text<0?0:2);
        out.name(name);out.put(412,pc);out.number(section);out.number(page);
        out.b.resize(512);out.b.insert(out.b.end(),bgr,bgr+pixels);
        out.block(data);out.number(0);out.zeros(512);
        Position verify(out.b);
        check(verify.vm==vm && verify.pc==pc && verify.text==text && verify.module==name && verify.millis==millis);
        writeFile(fs::u8path(destination),out.b);
        return 1;
    } catch(...) {return 0;}
}
