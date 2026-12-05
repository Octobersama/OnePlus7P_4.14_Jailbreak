#include <stdio.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#define SET_SIZE _IOW(0x77,3,size_t)
int main(int c,char**v){
  const char *p = c>1 ? v[1] : "/dev/ashmem";
  errno=0; int fd=open(p,O_RDWR);
  printf("open(%s)=%d errno=%d %s\n",p,fd,errno,strerror(errno));
  if(fd>=0){errno=0; int r=ioctl(fd,SET_SIZE,(size_t)4096);
    printf("set_size=%d errno=%d %s\n",r,errno,strerror(errno));
    void *m=mmap(NULL,4096,3,1,fd,0);
    printf("mmap=%p errno=%d %s\n",m,errno,strerror(errno));}
  return 0;}
