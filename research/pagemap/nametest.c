#include <stdio.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <dirent.h>
#include <sys/ioctl.h>
#define ASHMEM_SET_NAME _IOW(0x77, 1, char[256])
#define ASHMEM_GET_NAME _IOW(0x77, 2, char[256])
static int findfd(void){
  DIR*d=opendir("/dev");struct dirent*e;
  while(d&&(e=readdir(d))){if(strncmp(e->d_name,"ashmem",6)||!strcmp(e->d_name,"ashmem"))continue;
    char p[300];snprintf(p,sizeof p,"/dev/%s",e->d_name);
    int fd=open(p,O_RDWR);if(fd>=0){printf("using %s\n",p);closedir(d);return fd;}}
  return -1;}
static void hex(const unsigned char*b,int n){for(int i=0;i<n;i++){printf("%02x",b[i]);if(i%16==15)printf("\n");}printf("\n");}
int main(void){
  int fd=findfd(); if(fd<0){printf("no ashmem\n");return 1;}
  static unsigned char name[512];
  memset(name,'A',200); name[200]=0;
  int r=ioctl(fd,ASHMEM_SET_NAME,name); printf("set1 r=%d errno=%d\n",r,errno);
  static unsigned char out[512]; memset(out,0,sizeof out);
  r=ioctl(fd,ASHMEM_GET_NAME,out); printf("get1 r=%d errno=%d\n",r,errno); hex(out,0x60);
  /* second: NUL right where area+0x40 would be for prefix 7 */
  memset(name,'B',0x39); name[0x39]=0;
  r=ioctl(fd,ASHMEM_SET_NAME,name); printf("set2 r=%d errno=%d\n",r,errno);
  memset(out,0,sizeof out); r=ioctl(fd,ASHMEM_GET_NAME,out); printf("get2 r=%d errno=%d\n",r,errno); hex(out,0x60);
  memset(name,'C',0x3d); name[0x40]=0x08; name[0x41]=0; name[0x48]=0x77; name[0x49]=0;
  r=ioctl(fd,ASHMEM_SET_NAME,name); printf("set3 r=%d errno=%d\n",r,errno);
  memset(out,0,sizeof out); r=ioctl(fd,ASHMEM_GET_NAME,out); printf("get3 r=%d errno=%d\n",r,errno); hex(out,0x60);
  return 0;}
