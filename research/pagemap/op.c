#include <unistd.h>
#include <stdio.h>
#include <fcntl.h>
#include <errno.h>
#include <string.h>
#include <dirent.h>
int main(int c,char**v){
  const char *paths[]={"/dev/ashmem",0};
  for(int i=0;paths[i];i++){int fd=open(paths[i],O_RDWR);printf("%s -> fd=%d errno=%d %s\n",paths[i],fd,errno,strerror(errno));if(fd>=0)close(fd);}
  DIR*d=opendir("/dev");struct dirent*e;
  while(d&&(e=readdir(d))){if(strncmp(e->d_name,"ashmem",6))continue;
    char p[300];snprintf(p,sizeof p,"/dev/%s",e->d_name);
    int fd=open(p,O_RDWR);printf("%s -> fd=%d errno=%d %s\n",p,fd,errno,strerror(errno));if(fd>=0)close(fd);}
  return 0;}
