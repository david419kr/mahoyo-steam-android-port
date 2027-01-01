#include "include/Cloud.h"
#include "CloudCodec.h"
#include "save_store.h"
#include "shared_state.h"
#include <chrono>
#include <iomanip>
#include <set>
#include <sstream>

using namespace cloud;
namespace {
bool knownImage(const std::string &name) {
    return name.size()==11 && name.compare(0,3,"img")==0 && name.compare(7,4,".mzp")==0 &&
           name.find_first_not_of("0123456789",3)==7;
}
// Only merge monotonic unlocks. Keep PC settings, navigation and unknown
// fields unchanged. Never initialize Witch.gdb when the PC has none.
void merge(const fs::path &database,const fs::path &saves,const fs::path &out) {
    const auto original=unpack(readFile(database));
    check(original.size()>=492 && !std::memcmp(original.data(),"WitchProject_03",16));
    Reader r{original};
    size_t numbers=r.at(44),bits=r.at(52),images=r.at(60),settings=r.at(68);
    check(r.at(36)==0 && numbers==r.at(40) && r.at(48)==1028 && bits==numbers+1028 &&
          r.at(56)==260 && images==bits+260 && r.at(64)>=4 && settings==images+r.at(64) &&
          settings==original.size()-492 && r.at(128+numbers)==256 && r.at(128+bits)==2048);
    Writer pc{original};
    auto state=mahoyo::shared::read(saves/"shared.whp").value_or(mahoyo::shared::State{});
    state.variables.resize(4096);state.flags.resize(16384);
    constexpr int mask=(1<<1)|(1<<8)|(1<<9);
    size_t index=132+numbers+26*4;
    int pcMask=int(r.at(index));
    bool changed=(pcMask&mask&~state.variables[26])!=0;
    pc.put(index,pcMask|(state.variables[26]&mask));
    state.variables[26]|=pcMask&mask;
    for(unsigned i=0;i<=321;i++) {
        if(i>206&&i<256) continue;
        auto &byte=pc.b[132+bits+i/8];
        int bit=1<<(i%8);
        if(state.flags[i]) byte|=bit;
        else if(byte&bit) {state.flags[i]=1;changed=true;}
    }
    if(changed) {
        check(state.generation<uint64_t(INT64_MAX)-1);
        ++state.generation;
        mahoyo::shared::write(saves/"shared.whp",state);
    }

    std::set<std::string> mobile,known;
    auto seen=saves/"seen-images.whp";
    if(fs::exists(seen)) {
        auto doc=mahoyo::save::read(seen);
        std::istringstream rows(std::string(doc.hostExtra.begin(),doc.hostExtra.end()));
        std::string tag;rows>>tag;check(tag=="WOHSEEN1");
        while((rows>>std::ws).peek()!=EOF) {
            std::string name;check(rows.peek()=='"' && bool(rows>>std::quoted(name)) && !name.empty());
            mobile.insert(name);
        }
    }
    size_t start=128+images,end=128+settings,count=r.at(start),at=start+4;
    check(count<=end-at);
    bool newImages=false;
    for(size_t i=0;i<count;i++) {
        auto name=r.field(at,end-at);check(!name.empty());at+=name.size()+1;
        if(knownImage(name)) {
            known.insert(name);
            if(mobile.insert(name).second) newImages=true;
        }
    }
    check(at==end);
    if(newImages) {
        std::ostringstream result;result<<"WOHSEEN1\n";
        for(const auto &name:mobile) result<<std::quoted(name)<<'\n';
        auto str=result.str();mahoyo::save::Document document;
        document.hostExtra.assign(str.begin(),str.end());
        mahoyo::save::writeAtomic(seen,document);
    }
    Writer added;
    for(const auto &name:mobile) if(knownImage(name)&&!known.count(name)) added.name(name);
    if(!added.b.empty()) {
        pc.b.insert(pc.b.begin()+end,added.b.begin(),added.b.end());
        pc.put(start,uint32_t(count+added.b.size()/12));
        pc.put(64,uint32_t(r.at(64)+added.b.size()));pc.put(68,uint32_t(settings+added.b.size()));
    }
    if(pc.b!=original) {
        auto now=std::chrono::system_clock::now().time_since_epoch();
        auto data=pack(pc.b,uint32_t(std::chrono::duration_cast<std::chrono::milliseconds>(now).count()%1000));
        check(unpack(data)==pc.b);
        writeFile(out/"Witch.gdb",data);
    }
}
}
int mh_cloud_progress(const char *database,const char *saves,const char *output) {
    try { merge(fs::u8path(database),fs::u8path(saves),fs::u8path(output));return 1; }
    catch(...) {return 0;}
}
