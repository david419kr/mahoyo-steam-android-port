#include "asset_codecs.h"
#include <cstdio>
#include <iostream>
#include <iterator>
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif

int main() {
#ifdef _WIN32
    _setmode(_fileno(stdin), _O_BINARY);
    _setmode(_fileno(stdout), _O_BINARY);
#endif
    try {
        std::vector<uint8_t> src(std::istreambuf_iterator<char>{std::cin}, {});
        auto data = mahoyo::assets::decodeLenzu({src.data(),src.size()});
        return std::fwrite(data.data(),1,data.size(),stdout)==data.size()?0:1;
    } catch (const std::exception &e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
