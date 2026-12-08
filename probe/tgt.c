#include <stdio.h>
#include <unistd.h>
#include <pthread.h>
__attribute__((noinline)) int target(int a,int b){ return a*3+b; }
void* th(void*x){ int s=0; for(;;){ s+=target(7,(int)(long)x); usleep(100000);} }
int main(){ pthread_t t; pthread_create(&t,0,th,(void*)5); printf("target=%p\n",(void*)target); fflush(stdout); int s=0; for(;;){ s+=target(1,2); usleep(300000);} }
