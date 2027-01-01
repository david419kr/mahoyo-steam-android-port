#include "include/Media.h"
#include "asset_codecs.h"
#include "bitmap_geometry.h"
#include <algorithm>
#include <array>
#include <cctype>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <map>
#include <sstream>
#include <stdexcept>
#include <vector>

// The source archives have already passed the pinned Steam profile hashes.
// All outputs go to a new engine directory. The caller publishes it on success.
namespace {
namespace fs = std::filesystem;
using Buffer = std::vector<uint8_t>;
using mahoyo::assets::Bytes;
using Size = std::array<unsigned,2>;
void check(bool ok) { if (!ok) throw std::runtime_error("Invalid Steam data"); }
uint32_t word(Bytes b,size_t at,size_t count=4) {
    auto x=b.slice(at,count);
    uint32_t v=0;
    for(size_t i=0;i<count;i++) v|=uint32_t(x.data[i])<<(8*i);
    return v;
}
Bytes bytes(const Buffer &v) { return {v.data(),v.size()}; }
Buffer read(std::ifstream &f,uint64_t pos,size_t length) {
    check(length<=64u*1024*1024);
    Buffer data(length);
    check(bool(f.seekg(pos).read(reinterpret_cast<char*>(data.data()),length)));
    return data;
}
void write(const fs::path &path,const Buffer &data) {
    std::ofstream f(path,std::ios::binary);
    check(bool(f.write(reinterpret_cast<const char*>(data.data()),data.size()).flush()));
}
void write(const fs::path &path,const std::string &s) {
    std::ofstream f(path,std::ios::binary);
    check(bool((f<<s).flush()));
}
Size dimensions(std::ifstream &f,const mahoyo::assets::Entry &e,const Buffer &header) {
    auto b=bytes(header);
    if (!std::memcmp(b.data,"CompressedBG_MT",15)) return {word(b,16),word(b,20)};
    check(!std::memcmp(b.data,"mrgd00",6));
    size_t offset=8+8*word(b,6,2)+2048*word(b,8,2)+word(b,10,2);
    check(offset+16<=e.length);
    auto tile=read(f,e.offset+offset,16);
    auto t=bytes(tile);
    unsigned border=tile[15];
    return {word(t,0,2)-2*border*(word(t,8,2)-1),word(t,2,2)-2*border*(word(t,10,2)-1)};
}

struct Index {
    fs::path dest;
    std::map<std::string,Size> sizes;
    std::map<std::string,std::string> media,loops;
    size_t engineBytes=0;
    explicit Index(fs::path dir):dest(std::move(dir)) {
        for(auto sub:{"meta","scripts","fonts","text"}) fs::create_directories(dest/sub);
    }
    void add(const fs::path &path) {
        std::ifstream f(path,std::ios::binary);
        auto header=read(f,0,16);
        auto count=word(bytes(header),12);
        check(count<=524287);
        auto table=read(f,0,16+128*count);
        for(auto &entry:mahoyo::assets::hfaIndex(bytes(table),fs::file_size(path))) {
            auto name=entry.name;
            std::transform(name.begin(),name.end(),name.begin(),[](unsigned char ch){return std::tolower(ch);});
            auto dot=name.rfind('.');
            if(dot==std::string::npos) continue;
            auto ext=name.substr(dot);
            if(ext==".chs"||ext==".ctd"||ext==".ccit") {
                auto data=read(f,entry.offset,entry.length);
                if(data.size()>=15 && !std::memcmp(data.data(),"LenZu",5)) data=mahoyo::assets::decodeLenzu(bytes(data));
                engineBytes+=data.size();
                check(engineBytes<=256u*1024*1024);
                auto dir=ext==".chs"?"scripts":ext==".ctd"?"text":"fonts";
                write(dest/dir/(name+(ext==".ccit"?".bin":"")),data);
                continue;
            }
            if(ext==".hw") {
                check(entry.length>=68);
                auto data=read(f,entry.offset,68);
                auto h=bytes(data);
                check(word(h,0)==64 && word(h,8)==entry.length-64 && !std::memcmp(h.data+64,"OggS",4));
                std::ostringstream line;
                for(int i=12;i<=32;i+=4) line<<' '<<word(h,i);
                loops[name]=line.str();
                entry.offset+=64;
                entry.length-=64;
            } else if(ext==".mzp"||ext==".cbg") {
                check(entry.length>=32);
                auto size=dimensions(f,entry,read(f,entry.offset,32));
                check(size[0]&&size[1]&&uint64_t(size[0])*size[1]<=64u*1024*1024);
                sizes[name]=size;
            } else if(ext!=".mp4") continue;
            media[name]=path.filename().string()+" "+std::to_string(entry.offset)+" "+std::to_string(entry.length);
        }
    }
    void finish() {
        auto meta=dest/"meta";
        std::ifstream recipes(meta/"pairs.tsv");
        check(bool(recipes));
        std::string key,primary,patch;
        std::ostringstream geometry;
        size_t count=0;
        while(recipes>>key>>primary>>patch) {
            auto size=sizes.at(primary);
            auto &old=sizes.at(key);
            if(patch!="-") {
                geometry<<std::quoted(key)<<' '<<old[0]<<' '<<old[1]<<' '<<size[0]<<' '<<size[1]<<'\n';
                ++count;
            }
            old=size;
        }
        check(recipes.eof() && count>0 && media.size()==34728 && sizes.size()==24388);
        std::ostringstream header;
        header<<"WOHCOMPOSITEGEOMETRY1 "<<mahoyo::bitmap_geometry::Steam11PE<<' '
              <<mahoyo::bitmap_geometry::Steam11Authority<<' '<<count<<'\n';
        write(meta/"native-composite-geometry.tsv",header.str()+geometry.str());
        std::ostringstream images,entries,sounds;
        images<<"WOH_IMAGE_DIMENSIONS1\n";
        for(auto &[name,s]:sizes) images<<name<<'\t'<<s[0]<<'\t'<<s[1]<<'\n';
        for(auto &[name,record]:media) entries<<name<<' '<<record<<'\n';
        for(auto &[name,record]:loops) sounds<<name<<record<<'\n';
        write(meta/"image-dimensions.tsv",images.str());
        write(meta/"media.tsv",entries.str());
        write(meta/"audio-loop-map.tsv",sounds.str());
        write(meta/"game-edition.txt",std::string("WOHEDITION1\nofficial\n"));
        write(dest/".steam-ready",std::string("{\"schema\":1,\"buildId\":27223256}\n"));
    }
};
}

int mh_prepare_archive(const char *archive,const char *engine) {
    try {
        Index index(fs::u8path(engine));
        std::istringstream list(archive);
        std::string path;
        size_t files=0;
        while(std::getline(list,path)) {
            check(!path.empty() && ++files<=52);
            index.add(fs::u8path(path));
        }
        check(files==52);
        index.finish();
        return 1;
    } catch (...) { return 0; }
}
