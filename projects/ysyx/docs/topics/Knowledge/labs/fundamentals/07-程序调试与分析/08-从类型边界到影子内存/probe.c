#include <stdlib.h>
#include <stdint.h>
#include <stdio.h>
#include <sanitizer/asan_interface.h>
int main(int argc,char **argv) {
  if(argc!=2) return 2;
  unsigned char *p=calloc(8+5,1);
  if(!p)return 3;
  printf("poison=");
  for(int i=8;i<16;i++)printf("%d",!!__asan_address_is_poisoned((void*)((uintptr_t)p+i)));
  puts("");
  if(argv[1][0]=='b') {
    volatile int which=13;
    printf("byte=%u\n",(unsigned)p[which]);
    free(p);
    return 0;
  }
  free(p);
  int a[5]={10,20,30,40,77}, sum=0;
  int n=atoi(argv[1]);
  for(int i=0;i<=n;i++)sum+=a[i];
  printf("requested=%d sum=%d\n",n,sum);
  return 0;
}
