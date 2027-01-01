#include "include/Media.h"
#include "asset_codecs.h"
#include <cstdlib>
#include <cstring>
#include <climits>
#include <algorithm>
#include <cmath>
#define STB_VORBIS_HEADER_ONLY
#include "Vendor/stb_vorbis.c"

void mh_tint(uint8_t *rgba,size_t count,int mode,int rgb,int brightness,int contrast,const uint8_t *palette) {
    // SceneRenderer's palette lookup and integer byte operations happen before sampling.
    contrast = std::clamp(contrast,-127,127);
    brightness = std::clamp(brightness,-255,255);
    int lut[256];
    for (int i=0;i<256;++i) {
        const int v = std::clamp(i+brightness,0,255);
        lut[i] = contrast>0 ? std::clamp((v-contrast)*255/(255-2*contrast),0,255)
                             : v*(255+2*contrast)/255-contrast;
    }
    for (size_t i=0;i<count;++i,rgba+=4) {
        const int gray=(322*rgba[0]+1096*rgba[1]+112*rgba[2]+765)/1530;
        for (int j=0;j<3;++j) {
            int v=rgba[j];
            if (mode==1) v=(rgb>>(16-j*8))&255;
            else if (mode==2) v=gray;
            else if (mode==4) v=255-v;
            else if (mode>=5 && mode<=7) v=(7-mode==j)?gray:0;
            else if (palette) v=palette[(mode==3?gray:v)*3+j];
            rgba[j]=static_cast<uint8_t>(lut[v]);
        }
    }
}

void mh_transition_mask(const uint8_t *rgba,uint8_t *gray,size_t count,int progress,int strength) {
    const float hi=std::min(2.f,progress/128.f);
    const float lo=std::max(-1.f,progress/128.f-strength/256.f);
    uint8_t lut[256];
    for(int i=0;i<256;++i) {
        float x=strength==0 || hi<=lo ? (progress==0?1.f:0.f) : std::clamp((i/255.f-lo)/(hi-lo),0.f,1.f);
        lut[i]=static_cast<uint8_t>(std::round(255*x*x*(3-2*x)));
    }
    for(size_t i=0;i<count;++i) gray[i]=lut[rgba[i*4]];
}

uint8_t *mh_decode_font(const uint8_t *data, size_t length) {
    if (!data || !length) return nullptr;
    try {
        auto image = mahoyo::assets::decodeFontPage({data,length});
        auto output = static_cast<uint8_t *>(std::malloc(image.rgba.size()));
        if (output) std::memcpy(output,image.rgba.data(),image.rgba.size());
        return output;
    } catch (...) { return nullptr; }
}

void mh_release_image(void *owner) {
    delete static_cast<mahoyo::assets::Image *>(owner);
}

uint8_t *mh_decode_image(const uint8_t *base, size_t length, const uint8_t *patch,
                         size_t patchLength, int sample, int *width, int *height, void **owner,
                         const uint32_t *region) {
    *owner = nullptr;
    try {
        mahoyo::assets::Rect crop{};
        if (region) crop = {region[0],region[1],region[2],region[3]};
        auto image = new mahoyo::assets::Image(
            mahoyo::assets::decodeComposed({base,length}, {patch,patchLength}, crop, sample));
        *width = image->width;
        *height = image->height;
        *owner = image;
        return image->rgba.data();
    } catch (...) { return nullptr; }
}

uint8_t *mh_decode_catalog(const uint8_t *base, size_t length, const uint8_t *patch,
                           size_t patchLength, int language, int *width, int *height) {
    using namespace mahoyo::assets;
    if (language < 0 || language >= 5) return nullptr;
    try {
        const auto size = imageInfo({base,length});
        Rect crop{0,0,size.width,size.height};
        // Localized covers are five contiguous rows. The full-size CGs use
        // five rows of five 254px tiles, with a one-pixel outer gutter.
        if ((size.width==336 && size.height==945) || (size.width==352 && size.height==990)) {
            crop.top = language*(size.height/5);
            crop.bottom = crop.top+size.height/5;
        } else if (size.height==6352) {
            crop.top = 1+1270*language;
            crop.bottom = crop.top+1270;
        }
        const auto pixels = uint64_t(size.width)*(crop.bottom-crop.top);
        auto img = decodeComposed({base,length},{patch,patchLength},crop,pixels>12000000 ? 2:1);
        // MZP pads the right and bottom to tile boundaries. Never fit the
        // transparent storage area into the viewer along with the illustration.
        uint32_t w=img.width,h=img.height;
        if (size.width>352) {
            w=h=0;
            for (uint32_t y=0;y<img.height;++y) {
                const auto* row=img.rgba.data()+size_t(y)*img.width*4;
                for (uint32_t x=img.width;x>0;--x) {
                    if (row[4*(x-1)+3]) { w=std::max(w,x); h=y+1; break; }
                }
            }
            if (!w || !h) return nullptr;
        }
        auto out = static_cast<uint8_t*>(std::malloc(size_t(w)*h*4));
        if (!out) return nullptr;
        for (uint32_t y=0;y<h;++y)
            std::memcpy(out+size_t(y)*w*4,img.rgba.data()+size_t(y)*img.width*4,w*4);
        *width=w;
        *height=h;
        return out;
    } catch (...) { return nullptr; }
}

short *mh_decode_audio(const uint8_t *src, size_t length, int *rate, int *channels, int *frames) {
    if (!length || length > INT_MAX) return nullptr;
    stb_vorbis *v = stb_vorbis_open_memory(src, static_cast<int>(length), nullptr, nullptr);
    if (!v) return nullptr;
    auto info = stb_vorbis_get_info(v);
    unsigned count = stb_vorbis_stream_length_in_samples(v);
    short *pcm = nullptr;
    if (info.channels >= 1 && info.channels <= 2 && info.sample_rate >= 8000 &&
        info.sample_rate <= 192000 && count && count <= (96u<<20) / sizeof(short) / info.channels) {
        pcm = static_cast<short *>(std::malloc(count * info.channels * sizeof(short)));
        if (pcm) {
            *rate = info.sample_rate;
            *channels = info.channels;
            *frames = stb_vorbis_get_samples_short_interleaved(v, *channels, pcm, count * *channels);
            if (*frames <= 0) { std::free(pcm); pcm = nullptr; }
        }
    }
    stb_vorbis_close(v);
    return pcm;
}
