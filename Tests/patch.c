#include "OpenCAD.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

static uint8_t *load(const char *path,size_t *n){
    FILE *f=fopen(path,"rb");
    assert(f && !fseek(f,0,SEEK_END));
    long len=ftell(f);
    assert(len>0);
    *n=(size_t)len;
    rewind(f);
    uint8_t *data=malloc(*n);
    assert(data && fread(data,1,*n,f)==*n);
    fclose(f);
    return data;
}
int main(int argc,char **argv){
    assert(argc==4);
    size_t n;
    uint8_t *original=load(argv[1],&n),*copy=malloc(n);
    assert(copy && n>5222);
    OCLineUpdate updates[]={{0x3b,{150,0,0},{150,60,0}},{0x3e,{120,30,0},{120,90,0}}};
    memcpy(copy,original,n);
    int result=oc_patch_dwg(argv[1],copy,n,updates,2);
    printf("AC1015 patch result %d\n",result);
    assert(!result);
    size_t changed=0;
    for(size_t j=0;j<n;j++) if(original[j]!=copy[j]){
        // Only the coordinate bits and two CRC bytes of the two fixture lines.
        assert((j>=5052+10 && j<=5052+35) || (j>=5052+39 && j<=5052+40) ||
               (j>=5181+10 && j<=5181+35) || (j>=5181+39 && j<=5181+40));
        changed++;
    }
    assert(changed>0);
    printf("%zu changed bytes of %zu\n",changed,n);
    OCCurveUpdate curves[]={{0x3f,{32,62,0},20,0,acos(-1.)/3,1},{0x40,{76,72,0},8,0,0,0}};
    result=oc_patch_geometry(argv[1],copy,n,NULL,0,curves,2);
    printf("AC1015 curve result %d\n",result);
    assert(!result);
    size_t curve_bytes=0;
    for(size_t j=5222;j<n;j++) if(original[j]!=copy[j]){
        assert((j>=5233 && j<=5268) || (j>=5272 && j<=5273) ||
               (j>=5286 && j<=5311) || (j>=5315 && j<=5316));
        curve_bytes++;
    }
    assert(curve_bytes==22);
    printf("%zu changed bytes including two lines, circle and arc\n",changed+curve_bytes);
    FILE *out=fopen(argv[2],"wbx");
    assert(out && fwrite(copy,1,n,out)==n);
    fclose(out);
    memcpy(copy,original,n);
    curves[0].start=0.5; // Would grow a compressed bit-double.
    assert(oc_patch_geometry(argv[1],copy,n,NULL,0,curves,1)==4);
    curves[0].start=0;
    curves[0].radius=NAN;
    assert(oc_patch_geometry(argv[1],copy,n,NULL,0,curves,1)==4);
    curves[0].radius=20;
    assert(oc_patch_geometry(argv[1],copy,5272,NULL,0,curves,1)==4);
    assert(!memcmp(original,copy,n));
    copy[5272]^=1;
    assert(oc_patch_geometry(argv[1],copy,n,NULL,0,curves,1)==4);
    memcpy(copy,original,n);
    copy[5052+39]^=1;
    assert(oc_patch_dwg(argv[1],copy,n,updates,1)!=0);
    memcpy(copy,original,n);
    assert(oc_patch_dwg(argv[1],copy,5052+39,updates,1)!=0);
    assert(oc_patch_dwg(argv[1],copy,n,updates,0)!=0);
    updates[0].b.x=155;
    assert(oc_patch_dwg(argv[1],copy,n,updates,1)!=0);
    updates[0].b.x=NAN;
    assert(oc_patch_dwg(argv[1],copy,n,updates,1)!=0);
    updates[0].handle=0xdead;
    assert(oc_patch_dwg(argv[1],copy,n,updates,1)!=0);
    assert(!memcmp(original,copy,n));
    free(original);
    free(copy);
    copy=load(argv[3],&n);
    updates[0]=(OCLineUpdate){0x30,{1,0,0},{121,0,0}};
    assert(oc_patch_dwg(argv[3],copy,n,updates,1)==3);
    free(copy);
    return 0;
}
