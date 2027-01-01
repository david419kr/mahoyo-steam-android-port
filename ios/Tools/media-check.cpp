#include "Media.h"
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <sstream>
#include <unordered_map>
#include <vector>
#include <filesystem>
#include <stdexcept>
using namespace std;
namespace fs = std::filesystem;
struct Item { string path; size_t offset, size; };
int main(int argc,char** argv) {
    if (argc!=3) return 1;
    const fs::path engine(argv[1]),root(argv[2]);
    ifstream index(engine/"meta/media.tsv");
    unordered_map<string,Item> entries;
    string name;
    Item item;
    while (index>>name>>item.path>>item.offset>>item.size) {
        if (fs::file_size(root/item.path)<item.offset+item.size) throw runtime_error("Invalid range: "+name);
        entries[name]=item;
    }
    auto read=[&](const string& key){
        auto entry=entries.at(key);
        vector<uint8_t> data(entry.size);
        ifstream f(root/entry.path,ios::binary);
        if(!f.seekg(entry.offset).read(reinterpret_cast<char*>(data.data()),entry.size)) throw runtime_error(key);
        return data;
    };
    // Five localized images share a sheet. Check both the strip selection
    // and the final dimensions, including tile padding on a full-size CG.
    void* owner=nullptr;
    auto catalog=[&](const string& name,int width,int height,int stride){
        auto data=read(name);
        int w=0,h=0;
        auto full=mh_decode_image(data.data(),data.size(),nullptr,0,1,&w,&h,&owner,nullptr);
        if(!full || w<width || h<stride*4+height) throw runtime_error(name);
        const int pitch=w;
        for(int language=0;language<5;++language){
            auto view=mh_decode_catalog(data.data(),data.size(),nullptr,0,language,&w,&h);
            if(!view || w!=width || h!=height) throw runtime_error("Catalog size: "+name);
            const int y=language*stride+(stride==1270 ? 1:0);
            for(int row=0;row<h;++row)
                if(memcmp(view+4*w*row,full+4*pitch*(y+row),4*w)) throw runtime_error("Catalog language: "+name);
            free(view);
        }
        mh_release_image(owner);
    };
    catalog("th_img1378.mzp",336,189,189);
    catalog("nz1.mzp",352,198,198);
    catalog("img1974.mzp",1921,1076,1270);
    auto font=read("font_ko_h00.mzp");
    auto page=mh_decode_font(font.data(),font.size());
    if(!page) throw runtime_error("Missing font page");
    // CCIT places the space at (3,0) and the letter A at (373,146).
    int face=0,outline=0;
    for(int y=0;y<73;y++) {
        for(int x=3;x<29;x++) if(page[(1024*y+x)*4+3]) throw runtime_error("Opaque space");
        for(int x=373;x<431;x++) {
            auto p=page+((146+y)*1024+x)*4;
            if(p[0]>p[3]) throw runtime_error("Font alpha");
            face+=p[0]==255;
            outline+=p[3]>0 && p[0]==0;
        }
    }
    free(page);
    if(!face || !outline) throw runtime_error("Missing glyph face or outline");
    vector<string> images{"title_bg1.cbg","img0408.mzp","img1227.mzp","rule_01.cbg"};
    for(string language:{"ja","ko","en","zc","zt"}) {
        images.push_back("title_titlelogo_"+language+".cbg");
        images.push_back("title_menu_"+language+".cbg");
    }
    for(const auto& image:images) {
        auto data=read(image);
        int w=0,h=0;
        auto pixels=mh_decode_image(data.data(),data.size(),nullptr,0,1,&w,&h,&owner,nullptr);
        if(!pixels || w<=0 || h<=0) throw runtime_error(image);
        if (image=="img1227.mzp") {
            // Cross tile edges in both directions, including bilinear gutters.
            const uint32_t box[]{1019,507,1533,1019};
            int tw,th;
            void* tileOwner=nullptr;
            auto tile=mh_decode_image(data.data(),data.size(),nullptr,0,1,&tw,&th,&tileOwner,box);
            if(!tile || tw!=514 || th!=512) throw runtime_error("Invalid source region");
            for(int y=0;y<th;++y)
                if(memcmp(tile+4*y*tw,pixels+4*((y+507)*w+1019),4*tw)) throw runtime_error("Source tile shifted");
            mh_release_image(tileOwner);
        }
        if (image=="rule_01.cbg") {
            vector<uint8_t> mask(w*h);
            mh_transition_mask(pixels,mask.data(),mask.size(),0,256);
            for (auto v:mask) if (v!=255) throw runtime_error("Mask opening");
            mh_transition_mask(pixels,mask.data(),mask.size(),256,256);
            for (auto v:mask) if (v!=0) throw runtime_error("Mask closing");
        }
        mh_tint(pixels,w*h,2,0,0,0,nullptr);
        for (int i=0;i<w*h;i++) if (pixels[4*i]!=pixels[4*i+1] || pixels[4*i]!=pixels[4*i+2]) throw runtime_error("Gray conversion");
        mh_release_image(owner);
    }
    string base,patch;
    ifstream pairs(engine/"meta/pairs.tsv");
    if(!(pairs>>name>>base>>patch) || patch=="-") throw runtime_error("Missing sample pair");
    auto a=read(base),b=read(patch);
    int w,h;
    auto composed=mh_decode_image(a.data(),a.size(),b.data(),b.size(),2,&w,&h,&owner,nullptr);
    if(!composed) throw runtime_error("Failed to composite");
    mh_release_image(owner);
    auto sample=read("ssechoiced.hw");
    int rate,channels,frames;
    auto audio=mh_decode_audio(sample.data(),sample.size(),&rate,&channels,&frames);
    if(!audio || frames<=0 || channels<=0 || rate<=0) throw runtime_error("Vorbis effect");
    free(audio);
    cout<<entries.size()<<" ranges, "<<images.size()<<" images, 1 composite, masks, tones, Vorbis effect passed"<<endl;
}
