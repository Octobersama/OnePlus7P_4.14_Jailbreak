#include <stdio.h>
#include <unistd.h>
#include <fcntl.h>
#include <string.h>
int main(int c,char**v){
  char b[160];
  int n=snprintf(b,sizeof b,"MPBIN ran uid=%d euid=%d argc=%d\n",getuid(),geteuid(),c);
  int k=open("/dev/kmsg",O_WRONLY);
  if(k>=0){write(k,b,n);close(k);}
  int fd=open("/data/local/tmp/helper_bin_ran",O_WRONLY|O_CREAT|O_TRUNC,0644);
  if(fd>=0){write(fd,b,n);close(fd);}
  return 0;}
