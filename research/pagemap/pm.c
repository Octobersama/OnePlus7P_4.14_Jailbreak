#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/mman.h>
int main(void){
  size_t pg=4096; char *p=mmap(NULL,pg,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANONYMOUS,-1,0);
  p[0]='A';
  int fd=open("/proc/self/pagemap",O_RDONLY);
  if(fd<0){perror("open");return 1;}
  uint64_t e=0; off_t off=((uintptr_t)p/pg)*8;
  if(pread(fd,&e,8,off)!=8){perror("pread");return 1;}
  printf("va=%p entry=%016llx present=%llu pfn=%llx\n",p,(unsigned long long)e,
         (unsigned long long)(e>>63),(unsigned long long)(e&((1ULL<<55)-1)));
  return 0;
}
