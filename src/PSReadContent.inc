// Only the player queue reads this reduced signature. The decoder and
// network callbacks remain independent of image analysis and GPU work.
static BOOL PSReadContent(CVPixelBufferRef pixel,PSVisual *out,PSLumaGrid *luma){
    if(CVPixelBufferGetPixelFormatType(pixel)!=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)return NO;
    const int w=(int)CVPixelBufferGetWidth(pixel),h=(int)CVPixelBufferGetHeight(pixel);
    const int step=w/PSVisWidth;
    if(step<4 || w!=step*PSVisWidth || h!=step*PSVisHeight ||
       CVPixelBufferLockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly)!=kCVReturnSuccess)return NO;
    const uint8_t *y=CVPixelBufferGetBaseAddressOfPlane(pixel,0),*uv=CVPixelBufferGetBaseAddressOfPlane(pixel,1);
    if(y&&uv){
        const size_t sy=CVPixelBufferGetBytesPerRowOfPlane(pixel,0),sc=CVPixelBufferGetBytesPerRowOfPlane(pixel,1);
        PSReadLuma(luma,y,sy,w,h);
        const int a=step/8,b=3*step/8,c=5*step/8,d=7*step/8;
        int left=(step/4)&~1,right=(step*3/4)&~1;
        for(int j=0;j<PSVisHeight;j++){
            const uint8_t *line=y+sy*j*step;
            const uint8_t *top=uv+sc*(j*step+left)/2,*bottom=uv+sc*(j*step+right)/2;
            const uint8_t *r0=line+sy*a,*r1=line+sy*b,*r2=line+sy*c,*r3=line+sy*d;
            for(int i=0; i<PSVisWidth; i++){
                int x=i*step;
                int sum=r0[x+a]+r0[x+b]+r0[x+c]+r0[x+d]+r1[x+a]+r1[x+b]+r1[x+c]+r1[x+d]+
                        r2[x+a]+r2[x+b]+r2[x+c]+r2[x+d]+r3[x+a]+r3[x+b]+r3[x+c]+r3[x+d];
                int u=top[x+left]+top[x+right]+bottom[x+left]+bottom[x+right];
                int v=top[x+left+1]+top[x+right+1]+bottom[x+left+1]+bottom[x+right+1];
                out->cell[j*PSVisWidth+i]=(PSCell){sum,(u+2)/4,(v+2)/4};
            }
        }
    }
    CVPixelBufferUnlockBaseAddress(pixel,kCVPixelBufferLock_ReadOnly);
    return y&&uv;
}
