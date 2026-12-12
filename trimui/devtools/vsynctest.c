#include <fcntl.h>
#include <linux/fb.h>
#include <stdio.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>
#ifndef FBIO_WAITFORVSYNC
#define FBIO_WAITFORVSYNC _IOW('F', 0x20, __u32)
#endif
static double now_ms(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec*1e3+t.tv_nsec/1e6;}
int main(void){
  int fd=open("/dev/fb0",O_RDWR); __u32 z=0; double t=now_ms(), p=t;
  for(int i=0;i<8;i++){ int r=ioctl(fd,FBIO_WAITFORVSYNC,&z); double n=now_ms(); printf("waitforvsync r=%d dt=%.2f\n",r,n-p); p=n; }
  return 0; }
