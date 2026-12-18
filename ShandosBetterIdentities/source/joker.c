/* joker.dll: lets main.lua call the game's own "convert this AI for this player" function, which is native only (the
 * function behind the Alpha Wolf trait: owner, side, brain, damage, outline for everyone). Built by build.py.
 *
 * The function is found by its code (signature.h, made from the game's exe by build.py), never by a fixed address. After
 * a game update that changes it, nothing matches and every call is refused. The AI's own function table must also hold
 * that function, so a wrong object is refused too.
 *
 * A surrendered AI is stood up and armed first (see "ending a surrender").
 *
 * Lua calls these through package.loadlib. UE4SS doesn't export Lua's API, so the arguments are read straight from the
 * Lua 5.4 stack; joker_check(0x4A4F4B45, 1.5) proves the layout is the one expected before anything else is used.
 */
#include <windows.h>
#include <stdint.h>
#include "signature.h"

typedef struct { union { int64_t i; double n; void *p; } v; uint8_t tt; uint8_t pad[7]; } TValue;
typedef struct { TValue *func; } CallInfo;
typedef struct { void *next; uint8_t tt, marked, status, allowhook; uint16_t nci; TValue *top; void *g; CallInfo *ci; } LuaState;
enum { T_INT = 3, T_FLT = 0x13 };
enum { OK = 1, GAME_REFUSED = 0, BAD_ARGS = -1, NOT_FOUND = -2, NOT_UNIQUE = -3, BAD_OBJECT = -4, NO_UNDO = -5 };

typedef uint8_t (*convert_fn)(void *iface, float incoming, float outgoing, void *player_state);

static int readable(const void *p, size_t n) {
    MEMORY_BASIC_INFORMATION b;
    if ((uintptr_t)p < 0x10000 || !VirtualQuery(p, &b, sizeof b) || b.State != MEM_COMMIT) return 0;
    if (b.Protect & (PAGE_NOACCESS | PAGE_GUARD) || !(b.Protect & 0xEE)) return 0;
    return (uintptr_t)p + n <= (uintptr_t)b.BaseAddress + b.RegionSize;
}

static int matches(const uint8_t *p) {
    for (unsigned i = 0; i < SIG_LEN; i++)
        if (SIG_MASK[i] && p[i] != SIG[i]) return 0;
    return 1;
}

/* The one place in [base, base+len) with the function's code. Exported for build.py's test on the exe file. */
__declspec(dllexport) int64_t joker_scan(const uint8_t *base, uint64_t len) {
    int64_t hit = NOT_FOUND;
    if (len < SIG_LEN) return hit;
    for (uint64_t i = 0; i <= len - SIG_LEN; i++)
        if (base[i] == SIG[0] && base[i + 1] == SIG[1] && base[i + 2] == SIG[2] && matches(base + i)) {
            if (hit >= 0) return NOT_UNIQUE;
            hit = (int64_t)i;
        }
    return hit;
}

static convert_fn g_fn;
static int64_t g_found;   /* 0 = not looked yet, 1 = found, else the error */

static int64_t locate(void) {
    if (g_found) return g_found;
    const uint8_t *mod = (const uint8_t *)GetModuleHandleW(NULL);
    const IMAGE_NT_HEADERS64 *nt = (const void *)(mod + ((const IMAGE_DOS_HEADER *)mod)->e_lfanew);
    const IMAGE_SECTION_HEADER *s = IMAGE_FIRST_SECTION(nt);
    g_found = NOT_FOUND;
    for (int i = 0; i < nt->FileHeader.NumberOfSections; i++, s++)
        if (s->Name[0] == '.' && s->Name[1] == 't' && s->Name[2] == 'e' && s->Name[3] == 'x' && s->Name[4] == 't' && !s->Name[5]) {
            int64_t at = joker_scan(mod + s->VirtualAddress, s->Misc.VirtualSize);
            if (at < 0) return g_found = at;
            g_fn = (convert_fn)(mod + s->VirtualAddress + at);
            return g_found = OK;
        }
    return g_found;
}

static int args(LuaState *L, TValue **a) {
    if (!readable(L, sizeof *L) || !readable(L->ci, 8) || !readable(L->ci->func, 16)) return -1;
    int64_t n = (L->top - L->ci->func) - 1;
    if (n < 0 || n > 16) return -1;
    *a = L->ci->func + 1;
    return (int)n;
}
static int ret(LuaState *L, int64_t v) {
    L->top->v.i = v;
    L->top->tt = T_INT;
    L->top++;
    return 1;
}
static int num(const TValue *t, float *out) {
    if (t->tt == T_FLT) *out = (float)t->v.n; else if (t->tt == T_INT) *out = (float)t->v.i; else return 0;
    return *out > 0 && *out <= 10;
}

/* joker_check(0x4A4F4B45, 1.5) -> 1 when the function is there, else the reason. Calls nothing of the game's. */
__declspec(dllexport) int joker_check(LuaState *L) {
    TValue *a;
    if (args(L, &a) != 2 || a[0].tt != T_INT || a[0].v.i != 0x4A4F4B45 || a[1].tt != T_FLT || a[1].v.n != 1.5) return 0;
    return ret(L, locate());
}

/* ---- ending a surrender. The game has no function for it (nobody gets up again), so what its surrender function does is
 * undone here, with the game's own setters. They're reached from the AI's function table and from the surrender code itself,
 * and each is compared with the code expected first (0x100 = an address, not compared): nothing is called after a mismatch. */
enum { F_SURRENDERED = 0x1E35, F_CONFIGS = 0xC98, F_CONFIG_COUNT = 0xCA0, F_CURRENT = 0xCB8, F_WEAPON = 0xDC0,
       F_TARGET = 0xE40, F_INITIAL = 0xE44, F_FORBIDDEN = 0xE48, F_NAV = 0x20A8, F_SURRENDER_NAV = 0x1FE0, F_CAPTOR = 0x2138, AI_SIZE = 0x2290,
       V_TARGET = 0xD00, V_FORBID = 0xD08, V_UNEQUIP = 0xFD0, V_SURRENDER = 0x1258, V_OFF_LIST = 0xA58, SLOTS = 7, SLOT_KEPT = 5, COMBAT = 4, TAG_SIZE = 12 };
#define ANY 0x100
static const uint16_t C_THUNK[] = {0x48,0x83,0xEC,0x28,0x80,0xB9,0x84,0x01,0,0,3,0x74,7,0x33,0xD2,0xE8};
static const uint16_t C_HEAD[] = {0x45,0x33,0xED,0xC6,0x81,0x35,0x1E,0,0,1};                                  /* bIsSurrendered = 1 */
static const uint16_t C_TAG[] = {0xE8,ANY,ANY,ANY,ANY,0x41,0xB8,1,0,0,0,0x48,0x8B,0xCF,0x48,0x8B,0xF0,0x48,0x8D,0x90,ANY,ANY,0,0,0xE8};
static const uint16_t C_STANCE[] = {0xB2,5,0x48,0x8B,0xCF,0xE8};
static const uint16_t C_FORBID[] = {0x48,0x63,0xC2,0x45,0x02,0xC0,0x41,0xFE,0xC8,0x44,0,0x84,8,0x48,0x0E,0,0,0xC3};
static const uint16_t C_RESPAWN[] = {0x48,0x8D,0x93,0x98,0x0C,0,0,0x44,0x8B,0xC7,0x48,0x8B,0xCB,0xE8};
static const uint16_t C_TARGET[] = {0x48,0x89,0x5C,0x24,8,0x57,0x48,0x83,0xEC,0x20,0x8B,0xFA,0x48,0x8B,0xD9,0x39,0x91,0x40,0x0E,0,0};
static const uint16_t C_OFF_LIST[] = {0x48,0x83,0xEC,0x28,0x80,0xB9,0x84,0x01,0,0,3,0x74,5,0xE8};        /* for clients only, so its inside is called */
static const uint16_t C_REMOVE[] = {0x4C,0x8B,0xDC,0x49,0x89,0x53,0x10,0x53,0x48,0x83,0xEC,0x20,0x48,0x8B,0xD9,0x49,0x8D,0x43,0x10,0x48,0x81,0xC1,0xD0,0x13};
enum { AT_HEAD = 0x35, AT_TAG = 0x13B, AT_STANCE = 0x49F, AT_RESPAWN = 0x124 };
#define SAME(p, c) same((p), (c), sizeof(c) / sizeof(c[0]))
static int same(const uint8_t *p, const uint16_t *c, unsigned n) {
    if (!readable(p, n + 4)) return 0;
    for (unsigned i = 0; i < n; i++) if (c[i] != ANY && p[i] != c[i]) return 0;
    return 1;
}
static void *called(const uint8_t *e8) { return (void *)(e8 + 5 + *(const int32_t *)(e8 + 1)); }

typedef struct {
    void *(*tags)(void);
    void (*add_tag)(void *ai, const void *tag, int32_t n);
    void (*stance)(void *ai, uint8_t s);
    void (*forbid)(void *ai, int32_t slot, uint8_t on);
    void (*respawn)(void *ai, void *configs, int32_t slot);
    void (*target)(void *ai, int32_t slot);
    uint32_t tag;
} Undo;

/* Finds them all; table = the AI's function table. Exported for build.py's test on the exe file. */
__declspec(dllexport) int joker_undo(const uint8_t *const *table, Undo *u) {
    if (!readable(table, V_SURRENDER + 8)) return 0;
    const uint8_t *th = table[V_SURRENDER / 8], *un = table[V_UNEQUIP / 8], *fo = table[V_FORBID / 8], *ta = table[V_TARGET / 8];
    if (!SAME(th, C_THUNK) || !SAME(fo, C_FORBID) || !SAME(ta, C_TARGET) || !SAME(un + AT_RESPAWN, C_RESPAWN)) return 0;
    const uint8_t *s = called(th + 15);
    if (!SAME(s + AT_HEAD, C_HEAD) || !SAME(s + AT_TAG, C_TAG) || !SAME(s + AT_STANCE, C_STANCE)) return 0;
    u->tags = called(s + AT_TAG);
    u->tag = *(const uint32_t *)(s + AT_TAG + 20);
    u->add_tag = called(s + AT_TAG + 24);
    u->stance = called(s + AT_STANCE + 5);
    u->forbid = (void *)fo;
    u->respawn = called(un + AT_RESPAWN + 13);
    u->target = (void *)ta;
    return 1;
}
/* The game's "take this AI off this player's list of surrendered enemies" (the list is what allows only one at a time). */
typedef void (*off_list_fn)(void *player_state, void *ai);
__declspec(dllexport) off_list_fn joker_off_list(const uint8_t *const *ps_table) {       /* exported for build.py's test */
    if (!readable(ps_table, V_OFF_LIST + 8) || !SAME(ps_table[V_OFF_LIST / 8], C_OFF_LIST)) return 0;
    const uint8_t *f = called(ps_table[V_OFF_LIST / 8] + 13);
    return SAME(f, C_REMOVE) ? (off_list_fn)f : 0;
}
#define I32(p, o) (*(int32_t *)((p) + (o)))
#define PTR(p, o) (*(void **)((p) + (o)))
/* Two tags: IsSurrendering from the start, replaced by Surrendered (the one before it) after a grace period. Either one
 * makes the game choose the Panic stance for him again and again. Taking away one he doesn't have does nothing. */
static void calm(uint8_t *ai, const Undo *u) {
    uint8_t *tag = (uint8_t *)u->tags() + u->tag;
    u->add_tag(ai, tag, -1);
    u->add_tag(ai, tag - TAG_SIZE, -1);
    u->stance(ai, COMBAT);
}
__declspec(dllexport) void joker_end(uint8_t *ai, const Undo *u) {        /* exported for build.py's test */
    ai[F_SURRENDERED] = 0;
    for (int i = 0; i < SLOTS; i++)
        if (i != SLOT_KEPT && (int8_t)ai[F_FORBIDDEN + i] > 0) u->forbid(ai, i, 0);
    if (PTR(ai, F_NAV) == PTR(ai, F_SURRENDER_NAV)) PTR(ai, F_NAV) = 0;
    calm(ai, u);
    int32_t slot = I32(ai, F_INITIAL), n = I32(ai, F_CONFIG_COUNT);
    if (slot < 0 || slot >= n) slot = 0;
    if (n < 1 || n > 16) return;
    if (!PTR(ai, F_WEAPON)) {                       /* he dropped his gun: a new one, as the game does for slot 5 */
        u->respawn(ai, ai + F_CONFIGS, slot);
        I32(ai, F_TARGET) = -1;                     /* else "already going for that slot" */
    }
    u->target(ai, slot);
}

/* The AI and whether it's one: its interface's table must hold the conversion function. */
static uint8_t *the_ai(const TValue *a) {
    uint8_t *ai = a->v.p, *iface = ai + AI_IFACE;
    if (!readable(iface, 0x1420) || !readable(ai, AI_SIZE)) return 0;
    void **table = *(void ***)iface;
    for (int i = 0; i < 128 && readable(table + i, 8); i++)
        if (table[i] == (void *)g_fn) return ai;
    return 0;
}

/* joker_calm(ai address) -> 1 done. For one converted during the grace period: the second tag came afterwards. */
__declspec(dllexport) int joker_calm(LuaState *L) {
    TValue *a;
    int n = args(L, &a);
    if (n < 0) return 0;
    if (n != 1 || a[0].tt != T_INT) return ret(L, BAD_ARGS);
    int64_t ok = locate();
    if (ok != OK) return ret(L, ok);
    uint8_t *ai = the_ai(&a[0]);
    Undo u;
    if (!ai || ai[F_SURRENDERED]) return ret(L, BAD_OBJECT);
    if (!joker_undo(*(const uint8_t *const **)ai, &u)) return ret(L, NO_UNDO);
    calm(ai, &u);
    return ret(L, OK);
}

/* joker_convert(ai address, player state address, damage taken, damage dealt) -> 1 converted, 0 the game refused, < 0 why not
 * (then nothing was changed). A surrendered AI gets up first: the fighting brain has to be the last thing set. */
__declspec(dllexport) int joker_convert(LuaState *L) {
    TValue *a;
    float in, out;
    int n = args(L, &a);
    if (n < 0) return 0;
    if (n != 4 || a[0].tt != T_INT || a[1].tt != T_INT || !num(&a[2], &in) || !num(&a[3], &out)) return ret(L, BAD_ARGS);
    int64_t ok = locate();
    if (ok != OK) return ret(L, ok);
    uint8_t *ai = the_ai(&a[0]), *ps = a[1].v.p;
    if (!ai || !readable(ps, 0x1410)) return ret(L, BAD_OBJECT);
    if (ai[F_SURRENDERED]) {
        Undo u;
        uint8_t *captor = PTR(ai, F_CAPTOR);
        off_list_fn off_list = joker_off_list(*(const uint8_t *const **)ps);
        if (!off_list || !joker_undo(*(const uint8_t *const **)ai, &u)) return ret(L, NO_UNDO);
        joker_end(ai, &u);
        /* another player's captive: the same kind of object as ours, else it's left alone */
        if (captor && readable(captor, 0x1410) && PTR(captor, 0) == PTR(ps, 0)) off_list(captor, ai);
    }
    return ret(L, g_fn(ai + AI_IFACE, in, out, ps) ? OK : GAME_REFUSED);
}

BOOL WINAPI DllMain(HINSTANCE h, DWORD why, LPVOID r) { (void)h; (void)why; (void)r; return TRUE; }
