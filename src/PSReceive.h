#pragma once
#include <stdbool.h>
#include <stdatomic.h>
#include <sys/socket.h>

// More kernel space for bursts, never a prefill target. Darwin may reject a
// requested size; in that case keep the socket's working default. Do not
// change the transport's advertised receive window or system-wide settings.
static inline int PSConfigureVideoSocket(int fd){
    int n=0,type=0;
    socklen_t size=sizeof(type);
    if(fd<0||getsockopt(fd,SOL_SOCKET,SO_TYPE,&type,&size)||type!=SOCK_DGRAM)return 0;
    if(getsockopt(fd,SOL_SOCKET,SO_RCVBUF,&n,&size))return 0;
    for(int request=512*1024;request>n;request/=2){
        if(!setsockopt(fd,SOL_SOCKET,SO_RCVBUF,&request,sizeof(request)))break;
    }
#if defined(SO_NET_SERVICE_TYPE) && defined(NET_SERVICE_TYPE_VI)
    int service=NET_SERVICE_TYPE_VI;
    setsockopt(fd,SOL_SOCKET,SO_NET_SERVICE_TYPE,&service,sizeof(service));
#endif
    if(getsockopt(fd,SOL_SOCKET,SO_RCVBUF,&n,&size))return 0;
    return n;
}
typedef struct {
    double lastPicture,lastRequest;
    atomic_bool decoderError;
} PSRecovery;
static inline bool PSNeedKeyframe(PSRecovery *s,double now,bool picture,bool damagedReference){
    if(!s->lastPicture)s->lastPicture=now;
    if(picture)s->lastPicture=now;
    bool stalled=now-s->lastPicture>=.125;
    if(s->lastRequest && now-s->lastRequest<.650)return false;
    bool error=atomic_exchange(&s->decoderError,false);
    if(!stalled&&!error&&!damagedReference)return false;
    s->lastRequest=now;
    return true;
}
