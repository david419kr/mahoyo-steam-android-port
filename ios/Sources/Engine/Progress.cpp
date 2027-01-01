#include "include/Media.h"
#include "save_store.h"
#include "shared_state.h"
#include <algorithm>
#include <iomanip>
#include <set>
#include <sstream>

namespace {
using namespace mahoyo;
namespace fs = std::filesystem;
bool pristine(const shared::State &s) {
    return s.flags.size()>321 && s.flags[321] && std::count(s.flags.begin(),s.flags.end(),1)==1 &&
           std::all_of(s.variables.begin(),s.variables.end(),[](int n){return !n;});
}

void combineShared(const fs::path &local, const fs::path &incoming) {
    auto old = shared::read(local);
    auto next = shared::read(incoming).value();
    if (old) {
        const bool keep = !pristine(*old);
        next.generation = keep || !pristine(next) ? std::max(old->generation,next.generation)+1 : 1;
        next.variables.resize(std::max(next.variables.size(),old->variables.size()));
        for (size_t i=0; i<old->variables.size(); ++i) {
            if (i==26) next.variables[i] |= old->variables[i];
            else if (keep) next.variables[i] = old->variables[i];
        }
        next.flags.resize(std::max(next.flags.size(),old->flags.size()));
        for (size_t i=0; i<old->flags.size(); ++i) next.flags[i] |= old->flags[i];
    }
    shared::write(incoming,next);
}
void combineRegistry(const fs::path &local,const fs::path &incoming,bool trophy) {
    std::set<int> ids;
    std::set<std::string> images;
    for (auto &path : {local,incoming}) {
        if (!fs::exists(path)) continue;
        auto doc = save::read(path);
        std::istringstream rows(std::string(doc.hostExtra.begin(),doc.hostExtra.end()));
        std::string tag;
        rows >> tag;
        if (trophy) {
            int count,id;
            if (tag!="WOHTROPHY1" || !(rows>>count) || count<0 || count>26) throw save::Error("Trophies");
            for (int i=0;i<count;++i) {
                if (!(rows>>id) || id<1 || id>26) throw save::Error("ID");
                ids.insert(id);
            }
            if (rows>>tag) throw save::Error("Trailing data");
        } else {
            if (tag!="WOHSEEN1") throw save::Error("Images");
            while ((rows>>std::ws).peek()!=EOF) {
                std::string name;
                if (rows.peek()!='"' || !(rows>>std::quoted(name)) || name.empty() || name.size()>256 ||
                    name.find_first_of("/\\:\r\n")!=std::string::npos) throw save::Error("Image name");
                images.insert(name);
            }
        }
    }
    std::ostringstream out;
    if (trophy) {
        out<<"WOHTROPHY1 "<<ids.size()<<'\n';
        for (int id:ids) out<<id<<'\n';
    } else {
        out<<"WOHSEEN1\n";
        for (auto &name:images) out<<std::quoted(name)<<'\n';
    }
    auto text = out.str();
    save::Document dest;
    dest.hostExtra.assign(text.begin(),text.end());
    save::writeAtomic(incoming,dest);
}
}
int mh_validate_save(const char *file) {
    try { return !mahoyo::save::read(file).vm.empty(); } catch (...) { return 0; }
}
int mh_merge_progress(const char *target,const char *staged,int kind) {
    try {
        if (!kind) combineShared(target,staged);
        else combineRegistry(target,staged,kind==2);
        return 1;
    } catch (...) { return 0; }
}
