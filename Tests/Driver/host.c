// Loads the driver the way the audio server does, in this process only. Usage: host <OthoMicrophone.driver>
#include <CoreAudio/AudioServerPlugIn.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <unistd.h>
#include <math.h>
static int changes;static OSStatus Changed(AudioServerPlugInHostRef h,AudioObjectID o,UInt32 n,const AudioObjectPropertyAddress*a){changes++;return 0;}
static AudioServerPlugInHostInterface host={.PropertiesChanged=Changed};
static AudioServerPlugInDriverRef D;
static int shown(void){AudioObjectPropertyAddress a={'dev#','glob',0};UInt32 g;AudioObjectID l[4];(*D)->GetPropertyData(D,1,0,&a,0,0,16,&g,l);return g==8;}
static void sign(CFStringRef s){AudioObjectPropertyAddress a={'redy','glob',0};(*D)->SetPropertyData(D,4,0,&a,0,0,sizeof s,&s);}
static void play(double t){float x[480]={0};static double at=0;AudioServerPlugInIOCycleInfo c={0};for(int n=0;n<t*100;n++){c.mOutputTime.mSampleTime=at+=480;(*D)->DoIOOperation(D,4,5,0,kAudioServerPlugInIOOperationWriteMix,480,&c,x,0);usleep(10000);}}
static int fails;static void expect(int ok,const char*what){printf("%s %s\n",ok?"ok  ":"FAIL",what);fails+=!ok;}
int main(int c,char**v){
 CFURLRef u=CFURLCreateFromFileSystemRepresentation(0,(UInt8*)v[1],strlen(v[1]),1);
 CFBundleRef b=CFBundleCreate(0,u);CFPlugInRef p=CFPlugInCreate(0,u);if(!p){puts("no plugin");return 1;}
 CFArrayRef f=CFPlugInFindFactoriesForPlugInTypeInPlugIn(kAudioServerPlugInTypeUUID,p);printf("factories %ld\n",CFArrayGetCount(f));
 IUnknownVTbl**k=CFPlugInInstanceCreate(0,CFArrayGetValueAtIndex(f,0),kAudioServerPlugInTypeUUID);
 AudioServerPlugInDriverRef d;printf("query %d\n",(int)(*k)->QueryInterface(k,CFUUIDGetUUIDBytes(kAudioServerPlugInDriverInterfaceUUID),(void**)&d));
 D=d;(*d)->Initialize(d,&host);
 int bad=0;UInt32 sel[]={'bcls','clas','stdv','lnam','lmak','uid ','muid','tran','akin','clkd','livn','goin','dflt','sflt','ltnc','saft','stm#','ctrl','nsrt','nsr#','hidn','ring','dch2','srnd','ownd'};
 for(int id=2;id<=4;id+=2)for(int s=0;s<3;s++)for(int i=0;i<25;i++){AudioObjectPropertyAddress a={sel[i],s==0?'glob':s==1?'inpt':'outp',0};UInt32 z=0,g=0;char buf[512];OSStatus e=(*d)->GetPropertyDataSize(d,id,0,&a,0,0,&z);OSStatus r=(*d)->GetPropertyData(d,id,0,&a,0,0,512,&g,buf);if(e||r||z!=g){bad++;printf("bad %d %x %d %d %u %u\n",id,sel[i],e,r,z,g);}}
 UInt32 ss[]={'bcls','clas','stdv','sact','sdir','term','schn','ltnc','sfmt','pft ','sfma','pfta'};
 for(int id=3;id<=5;id+=2)for(int i=0;i<12;i++){AudioObjectPropertyAddress a={ss[i],'glob',0};UInt32 z,g;char buf[512];if((*d)->GetPropertyDataSize(d,id,0,&a,0,0,&z)||(*d)->GetPropertyData(d,id,0,&a,0,0,512,&g,buf)||z!=g){bad++;printf("bad stream %d %d\n",id,i);}}
 AudioObjectPropertyAddress a={'uidd','glob',0};CFStringRef q=CFSTR("com.quan.tonal.microphone.feed");AudioObjectID o;UInt32 g;(*d)->GetPropertyData(d,1,0,&a,sizeof q,&q,4,&g,&o);printf("feed by uid %u, property faults %d\n",o,bad);
 (*d)->StartIO(d,2,0);(*d)->StartIO(d,4,0);
 Float64 s1,s2;UInt64 h1,h2,sd;usleep(700000);(*d)->GetZeroTimeStamp(d,2,0,&s1,&h1,&sd);(*d)->GetZeroTimeStamp(d,4,0,&s2,&h2,&sd);printf("clock %.0f same on both %d\n",s1,s1==s2&&h1==h2);
 float x[512],y[512];int wrong=0;AudioServerPlugInIOCycleInfo t={0};
 for(int n=0;n<400;n++){for(int i=0;i<512;i++)x[i]=(float)(n*512+i+1);t.mOutputTime.mSampleTime=100000+n*512;(*d)->DoIOOperation(d,4,5,0,kAudioServerPlugInIOOperationWriteMix,512,&t,x,0);
  t.mInputTime.mSampleTime=100000+n*512-300;(*d)->DoIOOperation(d,2,3,0,kAudioServerPlugInIOOperationReadInput,512,&t,y,0);for(int i=0;i<512;i++){long w=n*512+i-300+1;float e=w>0?w:0;if(y[i]!=e)wrong++;}}
 t.mInputTime.mSampleTime=100000+400*512+65536*3-512*10;(*d)->DoIOOperation(d,2,3,0,kAudioServerPlugInIOOperationReadInput,512,&t,y,0);float m=0;for(int i=0;i<512;i++)m=fmaxf(m,fabsf(y[i]));
 printf("wrong samples %d, after Otho stops %.1f\n",wrong,m);(*d)->StopIO(d,2,0);(*d)->StopIO(d,4,0);
 expect(!shown(),"no microphone before Otho");
 sign(CFSTR("1"));expect(shown()&&changes==2,"it comes with Otho");
 (*d)->StartIO(d,2,0);usleep(800000);expect(shown(),"a slow microphone gets its time");
 sign(CFSTR("1"));(*d)->StartIO(d,4,0);play(1);expect(shown(),"it stays while Otho plays");
 usleep(400000);expect(shown(),"a short gap is no failure");
 usleep(400000);expect(!shown(),"it goes when Otho's sound stops in a call");
 sign(CFSTR("1"));expect(!shown(),"the same sign doesn't bring it back");
 sign(CFSTR("2"));expect(shown(),"a new one does");
 usleep(800000);expect(shown(),"it stays for an app that never stopped listening");
 (*d)->StopIO(d,4,0);(*d)->StopIO(d,2,0);
 usleep(5000000);expect(!shown(),"it goes when Otho gives no sign");
 sign(CFSTR("2"));expect(shown(),"it comes back with the next");
 sign(CFSTR("0"));expect(!shown(),"it goes when Otho leaves");
 return bad||wrong||m||fails;}
