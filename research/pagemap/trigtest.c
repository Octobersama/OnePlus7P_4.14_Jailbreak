#include <stdio.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>
int main(void){
  char *a[]={"trig",0}; char *e[]={0};
  execve("/data/local/tmp/trig",a,e);
  printf("execve errno=%d %s\n",errno,strerror(errno));
  return 0;}
