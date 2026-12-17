/* H2-2 early boot. Only inspect existing UBI layouts. No create/format operation. */
#define _FILE_OFFSET_BITS 64
#include <fcntl.h>
#include <stdint.h>
#include <unistd.h>
#include <string.h>
#include <stdio.h>
#ifndef H2_OFFLINE
#include <sys/ioctl.h>
#include <mtd/ubi-user.h>
#endif

enum { PEB=131072, VID=2048, DATA=4096, REC=172, MAXVOL=128 };
static uint32_t be(const unsigned char *p) {
    return (uint32_t)p[0]<<24 | (uint32_t)p[1]<<16 | (uint32_t)p[2]<<8 | p[3];
}
static int goodcrc(const unsigned char *p,int n) {
    uint32_t v=~0U;
    for(int a=0;a<n;a++){
        v ^= p[a];
        for(int b=0;b<8;b++) v=(v>>1)^((0U-(v&1))&0xedb88320U);
    }
    return v==be(p+n);
}
static int name_is(const unsigned char *p,const char *s){
    return !p[13] && p[14]==0 && p[15]==strlen(s) && !memcmp(p+16,s,strlen(s)+1);
}
static int layout(int fd,int mtd){
    unsigned char e[64], v[64], t[MAXVOL*REC];
    int n=mtd==5 ? 1248 : (mtd==2 ? 192 : 256);
    for(int b=0;b<n;b++){
        off_t off=(off_t)b*PEB;
        if(pread(fd,e,64,off)!=64 || memcmp(e,"UBI#\1",5) ||
           be(e+16)!=VID || be(e+20)!=DATA || !goodcrc(e,60)) continue;
        if(pread(fd,v,64,off+VID)!=64 || memcmp(v,"UBI!\1",5) ||
           be(v+8)!=0x7fffefff || be(v+12)>1 || !goodcrc(v,60)) continue;
        if(pread(fd,t,sizeof(t),off+DATA)!=(ssize_t)sizeof(t)) continue;
        int j;
        for(j=0;j<MAXVOL;j++) {
            unsigned char *r=t+j*REC;
            if(!goodcrc(r,168) || (j>=(mtd==4 ? 1 : 2) && be(r))) break;
        }
        if(j!=MAXVOL) continue;
        if(mtd==4){
            if(name_is(t,"h2data") && t[12]==1 && be(t)>=17 && be(t)<=256) return 0;
            continue;
        }
        if(!name_is(t,"rootfs") || !name_is(t+REC,"rootfs_data") ||
           t[REC+12]!=1 || (be(t+REC)<17 && !(mtd==2 && be(t+REC)==9 && t[REC+144]==1)) ||
           be(t)+be(t+REC)>(unsigned)n ||
           be(t+REC)>(unsigned)n) continue;
        if(mtd==5 && be(t)==384 && t[12]==1) return 0;
        if(mtd==2 && be(t)==38 && (t[12]==1 || t[12]==2)) return 0;
    }
    return 1;
}
int main(int argc,char **argv){
    if(argc<3 || argc>4) return 2;
    int fd=open(argv[2],O_RDONLY|O_CLOEXEC), r=1;
    if(fd<0) {perror(argv[2]);return 1;}
    int m=-1;
    if(argc==4 && (!strcmp(argv[3],"2")||!strcmp(argv[3],"5")||!strcmp(argv[3],"4")))
        m=argv[3][0]-'0';
    if(!strcmp(argv[1],"check") && m>0) r=layout(fd,m);
#ifndef H2_OFFLINE
    else if(!strcmp(argv[1],"attach") && m>0){
        struct ubi_attach_req a={.ubi_num=m==4?1:0,.mtd_num=m,.vid_hdr_offset=VID};
        r=ioctl(fd,UBI_IOCATT,&a);
    }else if(argc==3 && !strcmp(argv[1],"block")){
        struct ubi_blkcreate_req a={0};
        r=ioctl(fd,UBI_IOCVOLCRBLK,&a);
    }else if(argc==3 && !strcmp(argv[1],"unblock")) r=ioctl(fd,UBI_IOCVOLRMBLK);
    else if(argc==3 && !strcmp(argv[1],"detach")){
        int32_t n=0;
        r=ioctl(fd,UBI_IOCDET,&n);
    }
#endif
    if(r<0) perror(argv[1]);
    close(fd);
    return r!=0;
}
