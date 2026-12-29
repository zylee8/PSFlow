#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>
namespace ps {
// Procedural 30 Hz test chart with a fixed grid and moving, textured markers.
inline void chart(std::vector<uint8_t> &buffer,int w,int h,int n) {
    buffer.resize(w*h*3/2);
    auto y=buffer.data(),uv=y+w*h;
    const int unit=w/16;
    for(int j=0;j<h;j++){
        for(int i=0;i<w;i++){
            y[j*w+i]=uint8_t(33+12*i/w+((j%unit<2||i%unit<2)?10:0));
        }
    }
    std::fill(uv,uv+w*h/2,128);
    for(int k=0;k<3;k++){
        int cy=(2+2*k)*unit+unit/2;
        int cx=int(w*(.5+.37*std::sin(.047*n-k*.63)));
        int r=unit*(7-k)/10;
        for(int j=-r;j<=r;j++)for(int i=-r;i<=r;i++){
            int q=i*i+j*j;
            if(q>r*r)continue;
            int x=cx+i,b=cy+j;
            y[b*w+x]=uint8_t(q>r*r*.83?228:145+18*k+16*((i+j+2*unit)/(unit/6)%2));
            int c=(b/2)*w+(x&~1);
            uv[c]=uint8_t(180-k*50);uv[c+1]=uint8_t(90+k*20);
        }
    }
}
}
