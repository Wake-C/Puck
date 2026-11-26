#include "../gesture.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct { unsigned ms; Edge edge; uint16_t key; bool repeat, modified, lost; } Input;
enum { S = SpaceKey, B = 11, G = 5, X = 7 };
#define D(t,k) {t,Down,k,false,false,false}
#define U(t,k) {t,Up,k,false,false,false}
#define R(t,k) {t,Down,k,true,false,false}
// The keyboard released the key, but the event did not reach Puck.
#define LOST_UP(t,k) {t,Up,k,false,false,true}
#define TIMED_CASE(label,expect,hold,guard,...) do { const Input events[]={__VA_ARGS__}; run(label,expect,hold,guard,events,sizeof(events)/sizeof(*events)); } while (0)
#define CASE(label,expect,...) TIMED_CASE(label,expect,200,200,__VA_ARGS__)

// Model physical state separately from the sequence delivered to the tap.
static bool held[VirtualKeyCount];
static bool isDown(uint16_t key) { return held[key]; }
static bool sameApp(void) { return true; }

// Down/up edges use lowercase/uppercase; ! launches B's app, * launches G's.
// + denotes a modifier change delivered downstream.
static void run(const char *label, const char *expected, unsigned hold, unsigned guard, const Input *v, size_t n) {
    GestureTiming timing = {hold * 1000000ULL, guard * 1000000ULL};
    Gesture g = {0}; char output[256] = {0}; size_t size = 0;
    memset(held, 0, sizeof held);
    for (size_t i=0; i<n; ++i) {
        Input e=v[i];
        if (e.edge != Interrupt) held[e.key] = e.edge == Down;
        if (e.lost) continue;
        Action a=step(&g,&timing,e.edge,e.key,(e.ms+1)*1000000ULL,e.repeat,!e.modified,e.key==B || e.key==G,isDown,sameApp);
        if (a==Activate) output[size++]=e.key==G?'*':'!';
        if (a==ReplayThenPass) output[size++]='s';
        if (a!=Pass && a!=ReplayThenPass) continue;
        char c=e.key==S?'s':e.key==B?'b':e.key==G?'g':'x';
        output[size++]=e.edge==Interrupt?'+':e.edge==Up?(char)(c-'a'+'A'):c;
    }
    if (strcmp(output,expected)) { fprintf(stderr,"FAIL %s: expected %s, got %s\n",label,expected,output); exit(1); }
    puts(label);
}
static void timing_changes_and_reset(void) {
    GestureTiming timing = {300000000ULL, 500000000ULL};
    Gesture g = {0};
    if (step(&g,&timing,Down,S,1000000ULL,false,true,false,isDown,sameApp) != HoldSpace) goto fail;
    timing = (GestureTiming){50000000ULL, 500000000ULL};
    if (step(&g,&timing,Down,B,51000000ULL,false,true,true,isDown,sameApp) != Activate) goto fail;
    g = (Gesture){0};
    if (step(&g,&timing,Down,S,101000000ULL,false,true,false,isDown,sameApp) != HoldSpace) goto fail;
    if (step(&g,&timing,Down,B,151000000ULL,false,true,true,isDown,sameApp) != Activate) goto fail;
    return;
fail:
    fprintf(stderr,"FAIL timing changes and reset\n");
    exit(1);
}
int main(void) {
    timing_changes_and_reset();
    CASE("single tap preserved","sS",D(0,S),U(75,S));
    CASE("roll before threshold","sbSB",D(0,S),D(199,B),U(220,S),U(230,B));
    CASE("nested before threshold","sbBS",D(0,S),D(199,B),U(220,B),U(230,S));
    CASE("hold then release Space first; trigger repeats cannot leak","!",D(0,S),D(200,B),U(210,S),R(250,B),U(270,B));
    CASE("hold then release trigger first; leader repeats cannot retrigger","!",D(0,S),D(205,B),R(215,B),U(220,B),R(300,S),U(310,S));
    CASE("one hold launches B then G across a leader repeat","!*",D(0,S),D(250,B),U(275,B),R(500,S),D(800,G),U(825,G),U(860,S));
    CASE("a lost B release does not block the next Space+G","!*",
         D(0,S),D(250,B),LOST_UP(275,B),U(300,S),D(650,S),D(900,G),U(925,G),U(950,S));
    CASE("a fresh Space tap and ordinary B still type after a lost release","!sSbB",
         D(0,S),D(250,B),U(280,S),LOST_UP(300,B),D(650,S),U(675,S),D(700,B),U(725,B));
    CASE("drop only released B; keep swallowing held G until its release","!*sbBS",
         D(0,S),D(250,B),D(260,G),LOST_UP(275,B),U(300,S),D(650,S),R(660,G),D(700,B),U(715,B),U(730,G),U(750,S));
    CASE("a tardy B up cannot leak or flush a new pending Space","!*",
         D(0,S),D(250,B),LOST_UP(275,B),U(300,S),D(650,S),U(670,B),D(900,G),U(925,G),U(950,S));
    CASE("a fresh Space starts its own hold delay even if both releases were lost","!sgGS",
         D(0,S),D(250,B),LOST_UP(275,B),LOST_UP(300,S),D(650,S),D(690,G),U(710,G),U(750,S));
    CASE("overlapping triggers swallow both releases after leader up","!*",D(0,S),D(210,B),D(220,G),U(230,S),R(240,B),R(250,G),U(260,G),U(270,B));
    CASE("one hold can return to the first app without duplicate launches","!*!",
         D(0,S),D(250,B),R(280,B),U(300,B),D(320,G),U(350,G),D(370,B),U(400,B),U(450,S));
    CASE("unmapped and modified keys do not trigger an app","!xXgG*",D(0,S),D(250,B),U(260,B),D(270,X),U(280,X),{290,Down,G,false,true,false},U(295,G),D(310,G),U(320,G),U(330,S));
    CASE("releasing space ends the launcher layer immediately","!gG",D(0,S),D(205,B),U(210,S),D(220,G),U(230,G),U(240,B));
    CASE("unmapped key preserves text","sxXS",D(0,S),D(250,X),U(270,X),U(300,S));
    CASE("typing guard bypasses otherwise qualifying hold","xXsbBS",D(0,X),U(50,X),D(200,S),D(500,B),U(510,B),U(520,S));
    CASE("typing guard expires","xX!",D(0,X),U(50,X),D(250,S),D(450,B),U(460,S),U(470,B));
    CASE("a 1.36-second hold launches once despite Space and trigger repeats","!",
         D(0,S),R(500,S),R(900,S),R(1350,S),D(1360,B),R(1370,B),U(1380,B),U(1390,S));
    CASE("Space repeats remain native once the typing guard has passed through the hold","xXsssbBS",
         D(0,X),U(50,X),D(200,S),R(700,S),R(900,S),D(1000,B),U(1010,B),U(1020,S));
    CASE("Space repeats remain native after a real key settles a pending hold as typing","sbssBS",
         D(0,S),D(100,B),R(500,S),R(600,S),U(610,B),U(620,S));
    TIMED_CASE("short hold activates with long guard","!",50,500,D(0,S),D(50,B),U(60,B),U(70,S));
    TIMED_CASE("long hold rejects same interval with short guard","sbBS",300,50,D(0,S),D(50,B),U(60,B),U(70,S));
    TIMED_CASE("short guard expires independently of long hold","xX!",300,50,D(0,X),U(10,X),D(60,S),D(360,B),U(370,B),U(380,S));
    TIMED_CASE("long guard blocks independently of short hold","xXsbBS",50,300,D(0,X),U(10,X),D(60,S),D(360,B),U(370,B),U(380,S));
    TIMED_CASE("zero hold activates immediately","!",0,200,D(0,S),D(0,B),U(1,B),U(2,S));
    TIMED_CASE("zero guard allows immediate space after typing","xX!",50,0,D(0,X),U(10,X),D(10,S),D(60,B),U(70,B),U(80,S));
    TIMED_CASE("a repeat does not cancel a zero-threshold hold","!",0,0,D(0,S),R(1,S),D(2,B),U(3,B),U(4,S));
    TIMED_CASE("pre-threshold repeats do not move the hold's starting time","!",1000,0,
               D(0,S),R(100,S),R(950,S),D(1000,B),U(1010,B),U(1020,S));
    TIMED_CASE("pre-threshold repeats do not arm the hold before an early real key","sbBS",1000,0,
               D(0,S),R(100,S),R(950,S),D(999,B),U(1010,B),U(1020,S));
    CASE("system modifier chord passes","sS",{0,Down,S,false,true,false},{50,Up,S,false,true,false});
    CASE("modifier change commits pending space first","s+bBS",D(0,S),{50,Interrupt,0,false,true,false},D(300,B),U(320,B),U(330,S));
    CASE("two deliberate chords activate twice","!!",D(0,S),D(250,B),U(275,B),U(300,S),D(350,S),D(600,B),U(620,S),U(640,B));
    return 0;
}
