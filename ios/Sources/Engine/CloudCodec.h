#pragma once
#include <algorithm>
#include <cstdint>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <stdexcept>
#include <string>
#include <vector>

// Port of SteamSaveCodec.java. All sizes and intermediate history are bounded.
namespace cloud {
namespace fs = std::filesystem;
using Bytes = std::vector<uint8_t>;
constexpr size_t limit = 32*1024*1024;
inline void check(bool ok) { if (!ok) throw std::runtime_error("Unsupported Steam save"); }
inline Bytes readFile(const fs::path &path) {
    auto size = fs::file_size(path);
    check(size>0 && size<=16*1024*1024);
    Bytes data(size);
    std::ifstream file(path,std::ios::binary);
    check(bool(file.read(reinterpret_cast<char*>(data.data()),size)));
    return data;
}
inline void writeFile(const fs::path &path,const Bytes &data) {
    std::ofstream file(path,std::ios::binary);
    check(bool(file.write(reinterpret_cast<const char*>(data.data()),data.size()).flush()));
}
struct Reader {
    const Bytes &b;
    size_t p=0;
    size_t left() const { check(p<=b.size());return b.size()-p; }
    uint32_t at(size_t i, int width=4) const {
        check(i<=b.size() && size_t(width)<=b.size()-i);
        uint32_t v=0;
        for(int j=0;j<width;j++) v|=uint32_t(b[i+j])<<(8*j);
        return v;
    }
    uint32_t next() { auto v=at(p);p+=4;return v; }
    Bytes take(size_t n) {
        check(n<=left() && n<=limit);
        p+=n;return Bytes(b.begin()+p-n,b.begin()+p);
    }
    Bytes block(size_t stride=1) { return take(size_t(next())*stride); }
    std::string field(size_t i,size_t max)const {
        check(i<=b.size() && max<=b.size()-i);
        auto start=b.begin()+i, end=std::find(start,start+max,0);
        check(end!=start+max);
        return std::string(start,end);
    }
    size_t varint() {
        size_t result=0;
        for(int shift=0;shift<28;shift+=7) {
            check(left()>0);
            auto v=b[p++];result|=size_t(v&127)<<shift;
            if(v<128) return result;
        }
        throw std::runtime_error("Oversized run");
    }
};
struct Writer {
    Bytes b;
    void put(size_t i,uint32_t n,int width=4) {
        check(i<=limit && i+width<=limit);
        if(i+width>b.size()) b.resize(i+width);
        for(int j=0;j<width;++j) b[i+j]=uint8_t(n>>(j*8));
    }
    void number(uint32_t n) { put(b.size(),n); }
    void byte(uint8_t v) { b.push_back(v); }
    void zeros(size_t count) { check(count<=limit-b.size());b.resize(b.size()+count); }
    void raw(const Bytes &v) { check(v.size()<=limit-b.size());b.insert(b.end(),v.begin(),v.end()); }
    void block(const Bytes &v) { number(uint32_t(v.size()));raw(v); }
    void name(const std::string &s) { b.insert(b.end(),s.begin(),s.end());byte(0); }
    void real(double n) { float v=float(n);uint32_t bits;std::memcpy(&bits,&v,4);number(bits); }
    void varint(size_t n) {
        while(n>=128) {byte(uint8_t(n|128));n>>=7;}
        byte(uint8_t(n));
    }
};
inline uint32_t filter(Bytes &data,uint32_t seed,bool writing) {
    uint32_t sum=0,x=0;
    for(auto &v:data) {
        uint32_t product=seed*0x15a4e35u;
        seed=product+1;
        if(writing) v=uint8_t(v+(product>>16));
        sum+=v;x^=v;
        if(!writing) v=uint8_t(v-(product>>16));
    }
    return (sum&65535)|(x<<16);
}
inline Bytes unpack(const Bytes &file) {
    Reader in{file,16};
    check(file.size()>=32 && !std::memcmp(file.data(),"SDC FORMAT 1.00",16));
    auto seed=in.next(),len=in.next(),size=in.next(),checksum=in.next();
    check(len==in.left() && size && size<=limit && size<=9ull*len);
    auto encoded=in.take(len);
    check(filter(encoded,seed,false)==checksum);
    Bytes result;result.reserve(size);
    for(size_t i=0;i<len;) {
        int tag=encoded[i++];
        if(tag<128) {
            size_t n=tag+1;
            check(n<=len-i && n<=size-result.size());
            result.insert(result.end(),encoded.begin()+i,encoded.begin()+i+n);i+=n;
        } else {
            check(i<len);
            size_t n=((tag>>3)&15)+2, distance=((tag&7)<<8)+encoded[i++]+2;
            check(distance<=result.size() && n<=size-result.size());
            while(n--) result.push_back(result[result.size()-distance]);
        }
    }
    check(result.size()==size);return result;
}
inline Bytes pack(const Bytes &data,uint32_t millis) {
    check(!data.empty() && data.size()<=limit);
    Bytes encoded;
    for(size_t i=0;i<data.size();i+=128) {
        size_t n=std::min<size_t>(128,data.size()-i);
        encoded.push_back(uint8_t(n-1));
        encoded.insert(encoded.end(),data.begin()+i,data.begin()+i+n);
    }
    Writer result;result.name("SDC FORMAT 1.00");
    result.number(millis);result.number(uint32_t(encoded.size()));result.number(uint32_t(data.size()));
    result.number(filter(encoded,millis,true));result.raw(encoded);
    return std::move(result.b);
}
inline Bytes checkpoint(const Bytes &state,uint32_t millis) {
    Writer runs;runs.varint(state.size());
    for(size_t i=0;i<state.size();) {
        size_t start=i;
        while(i<state.size()&&!state[i]) ++i;
        runs.varint(i-start);
        if(i==state.size()) break;
        start=i++;
        while(i<state.size() && (state[i] || (i+1<state.size()&&state[i+1]))) ++i;
        runs.varint(i-start);
        runs.b.insert(runs.b.end(),state.begin()+start,state.begin()+i);
    }
    uint32_t length=12+uint32_t(runs.b.size());
    Writer out;
    const std::string magic="DCFS FORMAT 1.00";
    out.b.assign(magic.begin(),magic.end());
    out.number(2);out.number(length);out.number(length);
    out.number(1);out.number(uint32_t(state.size()));out.block(runs.b);out.varint(length);
    return pack(out.b,millis);
}
inline Bytes latest(const Bytes &packed) {
    auto decoded=unpack(packed);
    Reader in{decoded,16};
    check(decoded.size()>=24 && !std::memcmp(decoded.data(),"DCFS FORMAT 1.00",16));
    auto count=in.next();check(count>=2 && count<=8192);
    size_t total=0;std::vector<size_t> sizes;
    for(uint32_t i=0;i<count;i++) {
        auto n=in.next();check(n>=12 && n<=limit-total);
        total+=n;sizes.push_back(n);
    }
    auto history=in.take(sizes.front());history.reserve(total);
    for(size_t i=1;i<count;++i) {
        size_t end=history.size()+sizes[i];bool literal=false;
        while(history.size()<end) {
            size_t n=in.varint();check(n<=end-history.size());
            if(literal) {
                check(n<=in.left());
                history.insert(history.end(),decoded.begin()+in.p,decoded.begin()+in.p+n);in.p+=n;
            } else while(n--) history.push_back(history[history.size()-sizes.front()]);
            literal=!literal;
        }
    }
    check(!in.left());
    Reader r{history,total-sizes.back()};check(r.next()==1);
    auto size=r.next(),sizeOfRuns=r.next();check(size && size<=limit && sizeOfRuns==r.left() && r.varint()==size);
    Bytes state(size);
    for(size_t i=0;i<size;) {
        auto zeros=r.varint();check(zeros<=size-i);i+=zeros;
        if(i==size) break;
        auto n=r.varint();check(n && n<=size-i && n<=r.left());
        std::copy_n(history.begin()+r.p,n,state.begin()+i);
        r.p+=n;i+=n;
    }
    check(!r.left());return state;
}
}
