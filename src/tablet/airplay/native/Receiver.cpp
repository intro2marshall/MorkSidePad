// SPDX-License-Identifier: GPL-3.0-only
// padside Android bridge, adapted from AirPlayer v0.3.0 (seancheung).
// Uses the receiver's public callback API. The receiver alone performs pairing,
// authenticates streams and supplies the on-screen challenge.
#include <jni.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <stddef.h>
extern "C" {
#include "raop.h"
#include "android_raop_callbacks.h"
#include "android_dnssd_shim.h"
int random_pin(void);
unsigned char *SHA256(const unsigned char *,size_t,unsigned char *);
}
#define BRIDGE(name) Java_local_padside_touch_NativeBridge_##name
#define ENTRY(returnType) extern "C" JNIEXPORT returnType JNICALL

struct Receiver {
    android_callback_ctx_t events;
    jmethodID client;
    raop_callbacks_t handlers;
    raop_t *server;
    dnssd_t *records;
    char hardware[6];
};
static_assert(offsetof(Receiver,events)==0);
static Receiver *get(jlong id){return reinterpret_cast<Receiver *>(id);}

// Only the fingerprint of the public client identity crosses into the register.
// No device name, private material, challenge or address is stored or printed.
static bool notify(void *context,const char *identity,bool registration){
    auto *r=static_cast<Receiver *>(context);
    if(!r||!identity||!r->client)return false;
    size_t n=strnlen(identity,128);
    unsigned char fingerprint[32];
    if(n<32||n>=128||!SHA256(reinterpret_cast<const unsigned char *>(identity),n,fingerprint))return false;
    JavaVM *vm=r->events.jvm;
    JNIEnv *env=nullptr;
    int status=vm->GetEnv(reinterpret_cast<void **>(&env),JNI_VERSION_1_6);
    bool attach=status==JNI_EDETACHED;
    if(attach&&vm->AttachCurrentThread(&env,nullptr)!=JNI_OK)return false;
    if(!env)return false;
    bool success=false;
    jbyteArray digest=env->NewByteArray(sizeof fingerprint);
    if(digest){
        env->SetByteArrayRegion(digest,0,sizeof fingerprint,reinterpret_cast<const jbyte *>(fingerprint));
        if(!env->ExceptionCheck()){
            success=env->CallBooleanMethod(r->events.callback_obj,r->client,digest,
                                            registration?JNI_TRUE:JNI_FALSE)==JNI_TRUE;
        }
        env->DeleteLocalRef(digest);
    }
    if(env->ExceptionCheck()){env->ExceptionClear();success=false;}
    if(attach)vm->DetachCurrentThread();
    return success;
}
static bool known(void *c,const char *id){return notify(c,id,false);}
static void paired(void *c,const char *,const char *id,const char *){notify(c,id,true);}
static void quiet(void *,int,const char *){}
static void release(JNIEnv *env,Receiver *r){
    if(!r)return;
    if(r->server)raop_destroy(r->server);
    if(r->records)dnssd_destroy(r->records);
    if(r->events.callback_obj)android_callbacks_destroy(&r->events,env);
    free(r);
}
static bool configure(JNIEnv *env,Receiver *r,jobject callback,jbyteArray address,
                      const char *name,const char *file,jint width,jint height,jint fps){
    if(!callback||!address||env->GetArrayLength(address)!=6||!name||!file)return false;
    env->GetByteArrayRegion(address,0,6,reinterpret_cast<jbyte *>(r->hardware));
    jclass type=env->GetObjectClass(callback);
    if(!type)return false;
    r->client=env->GetMethodID(type,"airClient","([BZ)Z");
    env->DeleteLocalRef(type);
    if(!r->client||env->ExceptionCheck())return false;
    android_callbacks_init(&r->events,env,callback);
    if(env->ExceptionCheck()||!r->events.callback_obj)return false;
    r->events.require_pin=1;
    r->events.h265_enabled=1;
    android_callbacks_fill(&r->handlers,&r->events);
    if(r->handlers.cls!=&r->events)return false;
    r->handlers.register_client=paired;
    r->handlers.check_register=known;
    r->server=raop_init(&r->handlers);
    if(!r->server)return false;
    raop_set_log_callback(r->server,quiet,nullptr);
    char id[18];
    const auto *a=reinterpret_cast<const unsigned char *>(r->hardware);
    snprintf(id,sizeof id,"%02X:%02X:%02X:%02X:%02X:%02X",a[0],a[1],a[2],a[3],a[4],a[5]);
    if(raop_init2(r->server,0,id,file)<0)return false;
    int error=0;
    r->records=dnssd_init(name,static_cast<int>(strlen(name)),r->hardware,6,&error,1);
    if(error||!r->records)return false;
    raop_set_dnssd(r->server,r->records);
    dnssd_set_airplay_features(r->records,42,1);
    dnssd_set_airplay_features(r->records,0,0);
    dnssd_set_airplay_features(r->records,4,0);
    android_dnssd_set_codecs(r->records,0,1);
    raop_set_plist(r->server,"hls",0);
    raop_set_plist(r->server,"maxFPS",fps);
    raop_set_plist(r->server,"overscanned",0);
    raop_set_plist(r->server,"width",width);
    raop_set_plist(r->server,"height",height);
    raop_set_plist(r->server,"refreshRate",fps);
    return true;
}
ENTRY(jlong) BRIDGE(nativeInit)(JNIEnv *env,jobject,jobject callback,jbyteArray address,
                                 jstring name,jstring file,jint width,jint height,jint fps){
    auto *r=static_cast<Receiver *>(calloc(1,sizeof(Receiver)));
    if(!r)return 0;
    const char *n=env->GetStringUTFChars(name,nullptr);
    const char *f=n?env->GetStringUTFChars(file,nullptr):nullptr;
    bool ok=f&&configure(env,r,callback,address,n,f,width,height,fps);
    if(f)env->ReleaseStringUTFChars(file,f);
    if(n)env->ReleaseStringUTFChars(name,n);
    if(!ok){release(env,r);return 0;}
    return reinterpret_cast<jlong>(r);
}
ENTRY(jint) BRIDGE(nativeStart)(JNIEnv *,jobject,jlong id,jint requested){
    auto *r=get(id);
    if(!r||requested<1||requested>65535)return -1;
    int code=random_pin();
    if(code<0||code>9999||raop_set_plist(r->server,"pin",10000+code)!=0)return -1;
    unsigned short port=static_cast<unsigned short>(requested);
    if(raop_start_httpd(r->server,&port)<0)return -1;
    raop_set_port(r->server,port);
    if(!port||dnssd_register_raop(r->records,port)||dnssd_register_airplay(r->records,port)){
        raop_stop_httpd(r->server);
        return -1;
    }
    return port;
}
ENTRY(void) BRIDGE(nativeStop)(JNIEnv *,jobject,jlong id){
    auto *r=get(id);
    if(!r)return;
    raop_stop_httpd(r->server);
    dnssd_unregister_raop(r->records);
    dnssd_unregister_airplay(r->records);
}
ENTRY(void) BRIDGE(nativeDestroy)(JNIEnv *env,jobject,jlong id){release(env,get(id));}
ENTRY(jstring) BRIDGE(nativeGetRaopServiceName)(JNIEnv *env,jobject,jlong id){
    auto *r=get(id);
    const char *name=r?android_dnssd_get_raop_servname(r->records):nullptr;
    return name?env->NewStringUTF(name):nullptr;
}
ENTRY(jobjectArray) BRIDGE(nativeRecords)(JNIEnv *env,jobject,jlong id,jboolean audio){
    auto *r=get(id);
    if(!r)return nullptr;
    auto *d=r->records;
    int n=audio?android_dnssd_get_raop_txt_count(d):android_dnssd_get_airplay_txt_count(d);
    if(n<1||n>128)return nullptr;
    auto result=env->NewObjectArray(n*2,env->FindClass("java/lang/String"),nullptr);
    if(!result)return nullptr;
    for(int i=0;i<n;i++){
        const char *items[]={
            audio?android_dnssd_get_raop_txt_key(d,i):android_dnssd_get_airplay_txt_key(d,i),
            audio?android_dnssd_get_raop_txt_val(d,i):android_dnssd_get_airplay_txt_val(d,i)
        };
        for(int j=0;j<2;j++){
            if(!items[j])return nullptr;
            auto value=env->NewStringUTF(items[j]);
            if(!value)return nullptr;
            env->SetObjectArrayElement(result,i*2+j,value);
            env->DeleteLocalRef(value);
            if(env->ExceptionCheck())return nullptr;
        }
    }
    return result;
}
