/* Host simulation only. guard-under-test.inc contains h2_dma_watch verbatim. */
#include <assert.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdint.h>
typedef uint32_t u32;
typedef uint16_t u16;
#include <string.h>
typedef uint32_t __le32;
typedef uint8_t u8;
#define ZX_TX_QUEUE_LIMIT 256
#define ZX_NUM_TX_DESC 1024
#define ZX_DESC_SIZE 16
#define READ_ONCE(x) (x)
#define le32_to_cpu(x) (x)
#define min_t(t,x,y) ((t)(x)<(t)(y)?(t)(x):(t)(y))
#define lockdep_assert_held(p) assert(locked)
#define H2_HIST 32
#define H2_LAST 12
struct h2_point {
	u32 ms, prod, done, pending, hw, irq, polls, rx, bmu, ctrl;
	u32 reclaim, raw, last_nonzero, last_ms, stops, carrier, when;
};
struct h2_meta {
	u32 seq, hw, rx, irq_count, ms;
	u16 bp, len;
	u8 port, cpu;
};
struct h2_flight {
	struct h2_point history[H2_HIST];
	struct h2_meta tail[H2_LAST];
	u32 desc[3][4]; /* previous, next expected, following */
	u32 mark, n, used, head;
	bool frozen;
};

static u32 desc[ZX_NUM_TX_DESC][4];
struct work_struct { int n; };
struct zx_eth_adapter {
 unsigned char *base; int open_count,irq,tx_lock,napi,tx_timer;
 struct work_struct dma_watch; u32 tx_pending, tx_cur_idx, tx_complete_cnt;
 u32 seen_done, seen_hw, dma_stalls,dma_exercises,dma_failed,dma_retries;
 unsigned long quiet_since;
 void *tx_ring;
 struct h2_meta h2_meta[ZX_TX_QUEUE_LIMIT];
 struct h2_flight flight;
};
static struct zx_eth_adapter a;
static unsigned char mmio[256];
static unsigned long jiffies;
static u32 mock_progress, last;
static int stops,starts,sleeps,locked,irq,napi,rearmed,busy,second,advance,tries;
#define __iomem
#define ZX_DMA_BASE 0
#define ZX_TM_INT_MASK 128
#define ZX_TM_INT_RX 1
#define to_delayed_work(w) (w)
#define container_of(p,t,m) (&a)
#define rtnl_trylock() (!busy)
#define rtnl_unlock() ((void)0)
#define msecs_to_jiffies(x) (x)
#define jiffies_to_msecs(x) (x)
#define time_before(a,b) ((long)((a)-(b))<0)
#define spin_lock_bh(x) assert(!locked++)
#define spin_unlock_bh(x) assert(!--locked)
#define disable_irq(x) assert(!irq++)
#define enable_irq(x) assert(!--irq)
#define napi_disable(x) assert(!napi++)
#define napi_enable(x) assert(!--napi)
#define napi_schedule(x) assert(!locked&&!irq&&!napi)
#define hrtimer_cancel(x) assert(napi && irq)
#define writel(v,r) assert(irq && (r)==mmio+128)
#define readl(r) (assert((r)==mmio+0x6c),mock_progress)
#define dev_warn(...) ((void)0)
#define dev_notice(...) ((void)0)
#define udelay(x) assert((x)==10 && locked && irq && napi && stops==starts+1)
#define dma_wmb() assert(stops==starts+1)
#define usleep_range(x,y) do{assert(!locked && irq && napi);sleeps++;}while(0)
#define schedule_delayed_work(w,d) do{assert((d)==250);rearmed++;}while(0)
static void zx_tx_reclaim(struct zx_eth_adapter *ad) {
 assert(locked);
 if(second && ++tries==2){ad->tx_complete_cnt++;ad->tx_pending--;}
}
static void h2_point_locked(struct zx_eth_adapter *ad,struct h2_point *x,u32 hw,u32 when) {
 assert(locked);
 x->when=when;x->hw=hw;x->prod=ad->tx_cur_idx;x->pending=ad->tx_pending;x->done=ad->tx_complete_cnt;
}
static void h2_stall_record(struct zx_eth_adapter *ad,u32 done,u32 hw) {
 assert(irq && napi && locked && ad->flight.frozen && ad->tx_complete_cnt==done);
}
static void zx_dma_enable(struct zx_eth_adapter *ad,bool on){
 assert(locked && irq && napi && ad==&a);
 if(!on){assert(ad->flight.frozen);stops++;last=mock_progress;}
 else {starts++;assert(mock_progress==last);if(advance)mock_progress+=0x10000;}
}
#include "guard-under-test.inc"
static void setup(void){
 a=(struct zx_eth_adapter){.tx_ring=desc,.base=mmio,.open_count=4,.seen_done=41,.tx_complete_cnt=41,.tx_pending=3,.tx_cur_idx=44,.seen_hw=41};
 jiffies=2500;mock_progress=0x0029002c;
 stops=starts=sleeps=locked=irq=napi=rearmed=busy=second=advance=tries=0;
}
static void check(int n){
 int r=rearmed;
 h2_dma_watch(&a.dma_watch);
 assert(!locked && !irq && !napi && stops==n && starts==n && rearmed==r+1);
 assert(a.dma_stalls==(u32)n && a.dma_exercises==0);
}
#define PASS(msg) puts("PASS "msg)
int main(void){
 setup();busy=1;check(0);PASS("busy RTNL");
 setup();a.open_count=0;check(0);PASS("closed interfaces");
 setup();a.tx_pending=0;check(0);PASS("no pending");
 setup();mock_progress=0x00290029;check(0);PASS("hardware caught up");
 setup();a.tx_complete_cnt++;check(0);PASS("software advanced");
 setup();mock_progress+=0x10000;check(0);PASS("hardware advanced");
 setup();a.seen_hw=0xffff;mock_progress=0x00000002;check(0);PASS("hardware wraps");
 setup();a.seen_done=UINT32_MAX;a.tx_complete_cnt=0;check(0);PASS("software wraps");
 setup();jiffies=2499;check(0);PASS("timeout not yet reached");
 setup();second=1;check(0);PASS("recheck sees completion");
 setup();advance=1;check(1);assert(!a.dma_failed && !sleeps);PASS("progress after toggle");
 setup();check(1);assert(a.dma_failed==1 && sleeps==20);PASS("no progress recorded");
 jiffies+=2499;check(1);jiffies++;check(2);jiffies+=2500;check(2);
 assert(a.dma_failed==2 && a.dma_retries==2);PASS("two attempt cap");
 mock_progress+=0x10000;check(2);assert(!a.dma_retries);jiffies+=2500;check(3);PASS("retry budget after progress");
 setup();a.quiet_since=~0UL-499;jiffies=1999;check(0);jiffies=2000;check(1);PASS("time wraps");
 setup();a.tx_pending=1;a.tx_cur_idx=42;mock_progress=0x0029002a;check(1);
 assert(a.flight.frozen && a.flight.n==2 && a.flight.history[1].when==1);
 PASS("one pending, evidence frozen before recovery");
 struct h2_flight first=a.flight;
 jiffies+=2600;check(2);assert(!memcmp(&first,&a.flight,sizeof(first)));
 PASS("second attempt cannot overwrite first fault");
 setup();a.tx_pending=1;a.tx_complete_cnt=1024;a.tx_cur_idx=1025;a.seen_done=1024;a.seen_hw=1024;
 mock_progress=0x04000401;
 for(int i=0;i<12;i++)a.h2_meta[(1013+i)%256].seq=1013+i;
 desc[1023][0]=5;desc[0][1]=6;desc[1][2]=7;
 check(1);assert(a.flight.head==0 && a.flight.used==12);
 for(int i=0;i<12;i++)assert(a.flight.tail[i].seq==(u32)(1013+i));
 assert(a.flight.desc[0][0]==5&&a.flight.desc[1][1]==6&&a.flight.desc[2][2]==7);
 PASS("descriptor wrap and twelve metadata records");
 setup();jiffies=0;for(int i=0;i<40;i++)check(0);
 assert(a.flight.n==32 && a.flight.mark==8 && !a.flight.frozen);
 PASS("32 sample circular history");
 setup();jiffies=2499;check(0);assert(!a.flight.frozen);jiffies=2500;second=1;check(0);
 assert(!a.flight.frozen);
 PASS("completion before retry not frozen");
 return 0;
}
