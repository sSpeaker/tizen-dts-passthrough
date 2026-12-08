// ghdump <pid> <hexobj> : obj+12 -> GHashTable*, dump int keys/values (glib 2.6x layout, 32-bit)
#include <stdio.h>
#include <stdlib.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdint.h>
static int fd;
static uint32_t rd(uint32_t a){ uint32_t v=0; pread(fd,&v,4,a); return v; }
int main(int c,char**v){
  int pid=atoi(v[1]); uint32_t obj=strtoul(v[2],0,16); char p[64]; snprintf(p,64,"/proc/%d/mem",pid);
  fd=open(p,O_RDONLY); if(fd<0){perror("open");return 1;}
  uint32_t ht=rd(obj+12); printf("obj=%08x ht=%08x\n",obj,ht);
  for(int i=0;i<16;i++) printf("ht[%d]=%08x\n",i,rd(ht+4*i));
  return 0;
}
