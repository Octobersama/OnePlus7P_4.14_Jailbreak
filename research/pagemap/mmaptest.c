#include <stdio.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <dirent.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#define ASHMEM_SET_NAME _IOW(0x77, 1, char[256])
#define ASHMEM_SET_SIZE _IOW(0x77, 3, size_t)
static int findfd(const char *tag){
  DIR*d=opendir("/dev");struct dirent*e;
  while(d&&(e=readdir(d))){if(strncmp(e->d_name,"ashmem",6)||!strcmp(e->d_name,"ashmem"))continue;
    char p[300];snprintf(p,sizeof p,"/dev/%s",e->d_name);
    int fd=open(p,O_RDWR);if(fd>=0){printf("%s using %s fd=%d\n",tag,p,fd);closedir(d);return fd;}}
  return -1;}
int main(void){
  char nm[40]; memset(nm,'Z',sizeof nm); nm[32]=0;
  int fd=findfd("plain");
  printf("set_size=%d errno=%d\n", ioctl(fd,ASHMEM_SET_SIZE,(size_t)4096), errno);
  int r=ioctl(fd,ASHMEM_SET_NAME,nm); printf("plain set_name r=%d errno=%d\n",r,errno);
  void *p=mmap(NULL,4096,PROT_READ|PROT_WRITE,MAP_SHARED,fd,0);
  printf("mmap=%p errno=%d\n",p,errno);
  if(p!=MAP_FAILED){printf("munmap=%d errno=%d\n",munmap(p,4096),errno);}
  r=ioctl(fd,ASHMEM_SET_NAME,nm); printf("after munmap set_name r=%d errno=%d\n",r,errno);
  return 0;}
