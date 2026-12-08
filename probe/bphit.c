// bphit <pid> <hexaddr> <thumb:0|1> <timeout_s> : one-shot breakpoint on all threads, print regs, restore.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dirent.h>
#include <errno.h>
#include <signal.h>
#include <time.h>
#include <unistd.h>
#include <sys/ptrace.h>
#include <sys/wait.h>
#include <sys/user.h>
#define MAXT 512
static int tids[MAXT], nt=0;
static void attach_all(int pid){
  char p[64]; snprintf(p,sizeof p,"/proc/%d/task",pid);
  DIR*d=opendir(p); struct dirent*e;
  while((e=readdir(d))){ int t=atoi(e->d_name); if(t<=0) continue;
    if(ptrace(PTRACE_SEIZE,t,0,0)==0){ tids[nt++]=t; } }
  closedir(d);
}
int main(int c,char**v){
  if(c<5){fprintf(stderr,"usage\n");return 1;}
  int pid=atoi(v[1]); unsigned long a=strtoul(v[2],0,16); int th=atoi(v[3]); int to=atoi(v[4]);
  attach_all(pid); if(!nt){perror("seize");return 1;}
  // stop first thread to poke
  ptrace(PTRACE_INTERRUPT,tids[0],0,0); int st; waitpid(tids[0],&st,__WALL);
  unsigned long wa=a&~3UL; errno=0; long orig=ptrace(PTRACE_PEEKTEXT,tids[0],(void*)wa,0);
  if(errno){perror("peek");return 1;}
  long patched=orig;
  if(th){ int sh=(a&2)?16:0; patched=(orig&~(0xffffL<<sh))|(0xde01L<<sh); }
  else patched=0xe7f001f0;
  if(ptrace(PTRACE_POKETEXT,tids[0],(void*)wa,(void*)patched)){perror("poke");return 1;}
  printf("armed %lx orig=%08lx threads=%d\n",a,orig,nt); fflush(stdout);
  ptrace(PTRACE_CONT,tids[0],0,0);
  time_t t0=time(0); int hit=0;
  while(time(0)-t0<to){
    int t=waitpid(-1,&st,__WALL|WNOHANG);
    if(t<=0){ usleep(2000); continue; }
    if(WIFSTOPPED(st)){
      int sig=WSTOPSIG(st);
      if(sig==SIGTRAP && !(st>>16)){
        struct user_regs r; ptrace(PTRACE_GETREGS,t,0,&r);
        unsigned long pc=r.uregs[15];
        if((pc&~1UL)==a){
          printf("HIT tid=%d",t); for(int i=0;i<16;i++) printf(" r%d=%08lx",i,r.uregs[i]); printf(" cpsr=%08lx\n",r.uregs[16]);
          ptrace(PTRACE_POKETEXT,t,(void*)wa,(void*)orig);
          r.uregs[15]=a; ptrace(PTRACE_SETREGS,t,0,&r);
          hit=1; ptrace(PTRACE_CONT,t,0,0); break;
        }
        ptrace(PTRACE_CONT,t,0,(void*)(long)sig);
      } else if(st>>16){ ptrace(PTRACE_CONT,t,0,0); }   // group-stop/event
      else ptrace(PTRACE_CONT,t,0,(void*)(long)sig);
    }
  }
  if(!hit){ // restore via a stopped thread
    ptrace(PTRACE_INTERRUPT,tids[0],0,0); waitpid(tids[0],&st,__WALL);
    ptrace(PTRACE_POKETEXT,tids[0],(void*)wa,(void*)orig); ptrace(PTRACE_CONT,tids[0],0,0);
    printf("timeout, restored\n");
  }
  errno=0; long now=ptrace(PTRACE_PEEKTEXT,tids[0],(void*)wa,0);
  printf("final word=%08lx (orig %08lx)\n",now,orig);
  for(int i=0;i<nt;i++) ptrace(PTRACE_DETACH,tids[i],0,0);
  return 0;
}
