#!/usr/bin/env python3
"""Build the Umoria memory-fit probe trees for the C900 (Coherent 0.7.3).

usage: mkprobe.py UMORIA_SOURCE_DIR COHERENT_SYSROOT_INCLUDE OUTDIR [SEGLD_C]

Writes two host trees, each small enough for one Coherent floppy:
  OUTDIR/umsyn  synthetic tests: type sizes, big data (bss, one >64 KB
                object, initialised tables), malloc ceiling, and six
                ~20 KB code modules linked in growing sets, plus the
                runprobe shell script that drives the whole probe.
  OUTDIR/umsrc1, umsrc2  Umoria 5.6 sources, each fully preprocessed on the host
                (traditional cpp) against Coherent's headers plus stubs
                for what Coherent lacks (string.h, stdlib.h, curses.h).

Everything is K&R C: Coherent's cc has no prototypes.
"""
import os, random, re, shutil, subprocess, sys

# Write a text file, and make its directory when needed.
def w(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w', newline='\n') as f:
        f.write(text)

# Write the small test programs into directory d. Each asks one question
# about the C compiler or the memory of a process: how large the types are,
# whether 90 KB of variables fit, whether one array can exceed 64 KB, how
# much initialised data the linker takes, how much malloc gives, and how
# much code a program can have.
def synthetic(d):
    w(f'{d}/sizes.c', r'''#include <stdio.h>
int g;
int fn() { return 1; }
main()
{
	int l;
	printf("int %d long %d short %d ptr %d fptr %d\n", sizeof(int),
		sizeof(long), sizeof(short), sizeof(char *), sizeof(int (*)()));
	printf("global %lx stack %lx func %lx\n", (long)&g, (long)&l, (long)fn);
	exit(0);
}
''')
    w(f'{d}/dbss.c', r'''#include <stdio.h>
char a1[30000], a2[30000], a3[30000];
main()
{
	a1[29999] = 1; a2[29999] = 2; a3[29999] = 3;
	printf("dbss ok sum %d a1 %lx a3 %lx\n", a1[29999] + a2[29999] + a3[29999],
		(long)a1, (long)a3);
	exit(0);
}
''')
    w(f'{d}/dhuge.c', r'''#include <stdio.h>
char h[70000];
main()
{
	h[69999] = 7;
	printf("dhuge ok %d h %lx end %lx\n", h[69999], (long)h, (long)&h[69999]);
	exit(0);
}
''')
    # The source of an array with n random numbers, and the numbers. The
    # last one is compared when the test runs.
    def table(name, n, seed):
        r = random.Random(seed)
        vals = [str(r.randrange(1, 32000)) for _ in range(n)]
        rows = [', '.join(vals[i:i+12]) for i in range(0, n, 12)]
        return f'long {name}[{n}] = {{\n' + ',\n'.join(rows) + '\n};\n', vals
    t, v = table('t1', 6000, 1)
    w(f'{d}/di1.c', '#include <stdio.h>\n' + t + r'''main()
{
	printf("di1 ok %ld want ''' + v[-1] + r'''\n", t1[5999]);
	exit(0);
}
''')
    t1, v1 = table('u1', 10000, 2)
    t2, v2 = table('u2', 10000, 3)
    w(f'{d}/di2.c', '#include <stdio.h>\n' + t1 + t2 + r'''main()
{
	printf("di2 ok %ld %ld want ''' + v1[-1] + ' ' + v2[-1] + r'''\n",
		u1[9999], u2[9999]);
	exit(0);
}
''')
    w(f'{d}/mtest.c', r'''#include <stdio.h>
char *malloc();
main()
{
	long t;
	char *p, *first, *last;
	int n;
	t = 0; n = 0; first = last = 0;
	while (n < 600 && (p = malloc(1024)) != NULL) {
		if (first == 0) first = p;
		last = p; p[1023] = 1; t += 1024; n++;
	}
	printf("malloc total %ld first %lx last %lx\n", t, (long)first, (long)last);
	exit(0);
}
''')
    # struct members: K&R 1978 kept one member namespace for all structs
    w(f'{d}/memb.c', r'''#include <stdio.h>
struct a { char x; int ac; int level; };
struct b { int ac; long damage; char level; };
struct a sa;
struct b sb;
main()
{
	sa.ac = 1; sb.ac = 2; sa.level = 3; sb.level = 4;
	printf("memb ok %d %d %d %d\n", sa.ac, sb.ac, sa.level, sb.level);
	exit(0);
}
''')
    # code modules: 15 functions x 50 statements each (~20 KB of code)
    mods = ['k1', 'k2', 'k3', 'k4', 'k5', 'k6']
    for m in mods:
        r = random.Random(m)
        out = ['extern int g[];\n']
        for fi in range(15):
            out.append(f'int {m}f{fi}(a) int a;\n{{\n')
            for _ in range(50):
                i, j, k = r.randrange(64), r.randrange(64), r.randrange(64)
                out.append(f'\tg[{i}] = g[{j}] * a + g[{k}] - {r.randrange(1, 999)};\n')
            out.append('\treturn g[a & 63];\n}\n')
        out.append(f'int {m}all(a) int a;\n{{\n\tint s;\n\ts = 0;\n')
        for fi in range(15):
            out.append(f'\ts += {m}f{fi}(a);\n')
        out.append('\treturn s;\n}\n')
        w(f'{d}/{m}.c', ''.join(out))
    # Main programs that link 1, 2, ... 6 of these modules. The first one
    # that fails shows how much code fits.
    for n in range(1, 7):
        used = mods[:n]
        decl = ''.join(f'int {m}all();\n' for m in used)
        calls = ''.join(f'\ts += {m}all(3);\n' for m in used)
        w(f'{d}/cm{n}.c', '#include <stdio.h>\nint g[64];\n' + decl + r'''main()
{
	int s;
	s = 0;
''' + calls + f'''	printf("code set {n} ran %d\\n", s);
	exit(0);
}}
''')
    w(f'{d}/runsyn', runsyn())
    # can code run from the heap (another segment)? and what do objects look like?
    w(f'{d}/xheap.c', r'''#include <stdio.h>
char *malloc();
int g42;
int ret42(a) int a; { return a + 42; }
int endmark() { return 0; }
main()
{
	char *p, *s, *first;
	int n, i, (*fp)();
	s = (char *)ret42;
	n = (char *)endmark - s;
	printf("ret42 at %lx len %d:", (long)s, n);
	for (i = 0; i < n; i++)
		printf(" %02x", s[i] & 0xFF);
	printf("\n");
	first = malloc(1024);
	for (i = 0; i < 700; i++) {
		p = malloc(1024);
		if (p == NULL || (((long)p >> 24) & 0x7F) != (((long)first >> 24) & 0x7F))
			break;
	}
	if (p == NULL) { printf("no other segment\n"); exit(1); }
	for (i = 0; i < n; i++)
		p[i] = s[i];
	printf("copy at %lx (first block %lx), calling\n", (long)p, (long)first);
	fp = (int (*)())p;
	printf("heap call returned %d\n", (*fp)(1));
	exit(0);
}
''')
    w(f'{d}/tiny.c', r'''int g;
char buf[6];
extern int h();
int f(a) int a;
{
	g = a;
	buf[2] = a;
	return h(g) + 7;
}
''')
    w(f'{d}/tinym.c', r'''#include <stdio.h>
extern int f();
int h(x) int x; { return x * 2; }
main() { printf("tiny %d\n", f(5)); exit(0); }
''')
    w(f'{d}/rel.c', r'''#include <stdio.h>
extern int h();
extern char ext[];
int g;
static int sg = 5;
char buf[6];
char *msg = "hello";
char *tab[] = { "one", "two", buf };
int (*fps[])() = { h, 0 };
static int loc(x) int x; { return x + sg; }
int sw(n) int n;
{
	switch (n) {
	case 0: return 10;
	case 1: return 11;
	case 2: return 12;
	case 3: return 13;
	case 4: return 14;
	case 5: return 15;
	}
	return 0;
}
int f(a) int a;
{
	static int calls;
	int (*fp)();
	calls++;
	g = a;
	buf[2] = a;
	fp = loc;
	ext[1] = 'x';
	printf("%s %s %d\n", msg, tab[1], (*fp)(a));
	return (*fps[0])(g) + sw(a & 7) + calls;
}
''')
    w(f'{d}/relm.c', r'''#include <stdio.h>
extern int f();
char ext[4];
int h(x) int x; { return x * 2; }
main() { printf("rel %d\n", f(5)); exit(0); }
''')
    w(f'{d}/runx', '\n'.join([
        ': heap execution and object format probe', 'L=/work/um/x.log', 'cd /work/um',
        'echo "== xheap" > $L', 'cc xheap.c >> $L 2>&1', './l.out >> $L 2>&1', 'echo "run $?" >> $L',
        'echo "== tiny" >> $L', 'cc -c tiny.c >> $L 2>&1', 'cc -c tinym.c >> $L 2>&1',
        'od -x tiny.o >> $L 2>&1', 'nm tiny.o >> $L 2>&1',
        'ld -r -o tinyr.o tiny.o >> $L 2>&1', 'echo "ldr $?" >> $L', 'od -x tinyr.o >> $L 2>&1',
        'cc tinym.o tiny.o >> $L 2>&1', './l.out >> $L 2>&1', 'od -x l.out | sed -n 1,12p >> $L 2>&1',
        'nm l.out >> $L 2>&1',
        'cc -c rel.c >> $L 2>&1', 'cc -c relm.c >> $L 2>&1', 'nm rel.o >> $L 2>&1',
        'cc relm.o rel.o >> $L 2>&1', 'mv l.out rel.out', './rel.out >> $L 2>&1',
        'cp /lib/libc.a /work/um/libc.a', 'cp /lib/crts0.o /work/um/crts0.o',
        'sync', 'echo X DONE']) + '\n')

def segldtest(d, segld_src):
    """The hand-made large model: build segld inside Coherent and load
    rel.o + relm2.o (and a 40 KB-bss module that pushes them into other
    segments) from heap blocks."""
    shutil.copy(segld_src, f'{d}/segld.c')
    w(f'{d}/relm2.c', r'''#include <stdio.h>
extern int f();
char ext[4];
int h(x) int x; { return x * 2; }
int umain(argc, argv) int argc; char *argv[];
{
	printf("rel %d argc %d %s\n", f(5), argc, argv[0]);
	return 3;
}
''')
    w(f'{d}/big.c', r'''static char big[30000];
char cbig[30000];
int bigf() { big[1] = 1; cbig[2] = 2; return big[29999]; }
''')
    w(f'{d}/list1', 'rel.o\nrelm2.o\n')
    w(f'{d}/list2', ': a big module first\nbig.o\nrel.o\nrelm2.o\n')
    w(f'{d}/runld', '\n'.join([
        ': segld test', 'L=/work/um/ld.log', 'cd /work/um',
        'echo "== segld" > $L', 'cc segld.c >> $L 2>&1', 'echo "cc $?" >> $L',
        'mv l.out segld', 'size segld >> $L 2>&1',
        'cc -c rel.c >> $L 2>&1', 'cc -c relm2.c >> $L 2>&1', 'cc -c big.c >> $L 2>&1',
        'SEGLD=/work/um/segld', 'export SEGLD',
        'echo "== list1" >> $L', './segld -v list1 a b >> $L 2>&1', 'echo "run $?" >> $L',
        'echo "== list2" >> $L', './segld -v list2 >> $L 2>&1', 'echo "run $?" >> $L',
        'sync', 'echo LD DONE']) + '\n')

def runsyn():
    """Coherent sh: ':' comments only (a '#' line is a syntax error),
    no case, no backticks - everything unrolled on the host."""
    o = [': Umoria probe part 1, synthetic tests', 'L=/work/um/syn.log', 'cd /work/um',
         'echo "== ccx" > $L', '/bin/ccx < /dev/null >> $L 2>&1',
         'echo "== sizes" >> $L', 'cc sizes.c >> $L 2>&1', './l.out >> $L 2>&1']
    # Append the commands that compile one test, show its size, run it, and
    # write everything into the log.
    def build(tag, cmd):
        o.extend([f'echo "== {tag}" >> $L', 'rm l.out', f'{cmd} >> $L 2>&1',
                  'echo "cc $?" >> $L', 'size l.out >> $L 2>&1',
                  './l.out >> $L 2>&1', 'echo "run $?" >> $L'])
    build('memb cc', 'cc memb.c')
    build('memb ccx plain', '/bin/ccx memb.c')
    build('memb ccx pval', '/bin/ccx -VSPVAL memb.c')
    build('memb ccx inu', '/bin/ccx -VSINU memb.c')
    build('memb ccx ureg uvar', '/bin/ccx -VSUREG -VSUVAR memb.c')
    for t in ['di1', 'di2']:
        build(t, f'cc {t}.c')
    o.append('df >> $L 2>&1')
    o.append('echo "== modules" >> $L')
    for m in ['k1', 'k2', 'k3', 'k4', 'k5', 'k6']:
        o.extend([f'cc -c {m}.c >> $L 2>&1', f'size {m}.o >> $L 2>&1'])
    o.append('cc -c cm1.c cm2.c cm3.c cm4.c cm5.c cm6.c >> $L 2>&1')
    for n in range(1, 7):
        build(f'set {n}', f'cc cm{n}.o ' + ' '.join(f'k{i}.o' for i in range(1, n+1)))
    o.extend(['sync', 'echo SYN DONE'])
    return '\n'.join(o) + '\n'

# The shell script that compiles the difficult Umoria files, each with
# three different settings of the compiler, and writes the first messages
# of each into the log.
def runum(parts, label):
    o = [': Umoria probe part 2, compile the failing files', 'L=/work/um/um.log', 'echo "== umoria" > $L']
    for p in (1, 2, 3):
        o.append(f'cd /work/um/src{p}')
        for n in parts[p]:
            b = n[:-2]
            for flags, tag in (('-VSPVAL -VSUREG -VSUVAR', ''), ('-VSPVAL -VSUVAR', ' no-VSUREG'),
                               ('-VSPVAL', ' plain')):
                o.extend([f'/bin/ccx {flags} -c {n} > /work/um/err.txt 2>&1',
                          f'echo "-- {label[n]}{tag} cc $?" >> $L',
                          'grep -v Strict /work/um/err.txt | sed -n 1,4p >> $L', f'rm {b}.o', 'sync'])
    o.extend(['sync', 'echo UM DONE'])
    return '\n'.join(o) + '\n'


# Headers that Umoria includes and Coherent does not have. They hold just
# enough for the compiler to go on.
STUBS = {
    'string.h': 'char *strcpy(), *strncpy(), *strcat(), *strncat(), *strchr(), *strrchr();\n'
                'char *index(), *rindex();\nint strcmp(), strncmp(), strlen();\n',
    'strings.h': '#include <string.h>\n',
    'memory.h': 'char *memcpy(), *memset();\n',
    'stdlib.h': 'char *malloc(), *calloc(), *realloc(), *getenv();\nlong atol();\nint atoi(), abs();\n',
    'unistd.h': '',
    'time.h': '#include <sys/time.h>\n',
    'ncurses.h': '#include <curses.h>\n',
    'limits.h': '#define UINT_MAX 0xFFFF\n#define INT_MAX 32767\n#define LONG_MAX 2147483647L\n',
    'fcntl.h': '#define O_RDONLY 0\n#define O_WRONLY 1\n#define O_RDWR 2\n',
    'sys/file.h': '#define O_RDONLY 0\n#define O_WRONLY 1\n#define O_RDWR 2\n',
    'sys/param.h': '#define MAXPATHLEN 128\n',
    'sys/ioctl.h': '#include <sgtty.h>\n',
    'sys/wait.h': '',
    'termio.h': '#include <sgtty.h>\n',
    'curses.h': '''#ifndef CURSES_STUB
#define CURSES_STUB
#include <stdio.h>
typedef struct _win { int _cury, _curx, _maxy, _maxx; } WINDOW;
extern WINDOW *stdscr, *curscr, *newwin();
extern int LINES, COLS;
#define ERR (-1)
#define OK 0
#ifndef TRUE
#define TRUE 1
#define FALSE 0
#endif
#define bool char
#define getyx(w, y, x) ((y) = (w)->_cury, (x) = (w)->_curx)
#endif
''',
}

# Constants that Umoria expects from the headers of other systems.
COMPAT = """#define O_CREAT 0x100
#define O_EXCL 0x200
#define O_TRUNC 0x400
#define L_SET 0
#define SIGFPE 12
#define SIGILL 13
#define SIGIOT 14
#define SIGBUS 15
#define LOCK_SH 1
#define LOCK_EX 2
#define LOCK_NB 4
#define LOCK_UN 8
#define L_INCR 1
#define L_XTND 2
"""

def stripvoid(text):
    """Coherent's code generator dies on (void) applied to a call that
    returns a pointer or long ("No match / Cast S8"): drop the casts."""
    return re.sub(r'\(void\)\s*(?=[A-Za-z_(*])', '', text)

def bodies(text):
    """Top-level function bodies of preprocessed C as (header start,
    body start, body end) - a body is a top-level brace that follows ')'
    or (K&R parameter declarations) ';'."""
    out = []
    i, n, depth = 0, len(text), 0
    while i < n:
        c = text[i]
        if c in '"\'':  # skip a string or character constant, braces in it do not count
            q = c; i += 1
            while i < n and text[i] != q:
                i += 2 if text[i] == '\\' else 1
        elif c == '{':
            if depth == 0:
                prev = text[:i].rstrip()[-1:]
                isfunc = prev in (')', ';')
                bstart = i
            depth += 1
        elif c == '}':
            depth -= 1
            if depth == 0 and isfunc:
                # the declarator line: the last line before the body that
                # starts in column 0 with a name and ends with ')'
                h = bstart
                for m in re.finditer(r'^[A-Za-z_][^;{}\n]*\)[ \t]*$', text[:bstart], re.M):
                    h = m.start()
                out.append((h, bstart, i + 1))
        i += 1
    return out

def bisect(name, text, d):
    """One file per function: that function whole, every other body
    emptied, to find which function trips cc's 'address error'."""
    bs = bodies(text)
    names = []
    for k, (h, b0, b1) in enumerate(bs):
        out, pos = [], 0
        for j, (hh, c0, c1) in enumerate(bs):
            if j == k:
                continue
            out.append(text[pos:c0] + '{}')
            pos = c1
        out.append(text[pos:])
        fn = re.findall(r'(\w+)\s*\(', text[h:b0])
        u = f'{name[:3]}{name[-3]}{k}.c'
        w(f'{d}/{u}', ''.join(out) + '\n')
        names.append((u, fn[0] if fn else '?'))
    return names

def sources(src, d, sysroot):
    """Preprocess each Umoria .c on the host against Coherent's own
    headers (sysroot) plus stubs for what Coherent lacks: Coherent's cpp
    crashes on #if defined() and has no #elif, both used by Umoria."""
    stubs = os.path.join(d, 'stubs')
    for name, text in STUBS.items():
        w(f'{stubs}/{name}', text)
    os.makedirs(d, exist_ok=True)
    cfg = open(os.path.join(src, 'config.h')).read()
    cfg = cfg.replace('#define DEBIAN_LINUX', '/* not DEBIAN_LINUX */')
    tmp = os.path.join(d, 'hdr')
    os.makedirs(tmp, exist_ok=True)
    for name in os.listdir(src):
        if name.endswith('.h'):
            shutil.copy(os.path.join(src, name), tmp)
    w(f'{tmp}/config.h', cfg)
    w(f'{stubs}/c900compat.h', COMPAT)
    bad = []
    outs = []
    # Run each source file through the preprocessor of the host. The
    # options hide everything that belongs to the host, so that only the
    # headers of Coherent count.
    for name in sorted(os.listdir(src)):
        if not name.endswith('.c'):
            continue
        shutil.copy(os.path.join(src, name), tmp)
        r = subprocess.run(['gcc', '-E', '-P', '-traditional-cpp', '-nostdinc',
                            '-undef', '-DZ8001', '-DCOHERENT', '-DNO_STDINT', '-Dunix', '-Dentry=c9entry',
                            '-I', tmp, '-I', stubs, '-I', sysroot,
                            '-include', os.path.join(stubs, 'c900compat.h'),
                            os.path.join(tmp, name)],
                           capture_output=True, text=True)
        if r.returncode:
            bad.append(name)
            print(f'host cpp failed on {name}:\n{r.stderr[:2000]}')
            continue
        text = stripvoid('\n'.join(ln for ln in r.stdout.split('\n') if ln.strip()))
        outs.append((name, text + '\n'))
    shutil.rmtree(d)
    if bad:
        raise SystemExit(f'host cpp failed on {bad}')
    # the files that still fail: whole, or one unit per function for the
    # ones that crash cc ("address error"), over three floppies
    BISECT = ('dungeon.c', 'misc1.c', 'moria1.c', 'moria2.c', 'recall.c')
    WHOLE = ()
    FAILING = ('dungeon', 'loc_symbol', 'py_bonuses', 'calc_bonuses', 'minus_ac', 'roff_recall')
    tmpd = d + '_units'
    todo, label = [], {}
    for name, text in outs:
        if name in WHOLE:
            todo.append((name, text)); label[name] = name[:-2]
        elif name in BISECT:
            for u, fn in bisect(name, text, tmpd):
                if fn not in FAILING:
                    continue
                t = re.sub(r'^[ \t]+', '', open(f'{tmpd}/{u}').read(), flags=re.M)
                todo.append((u, t))
                label[u] = f'{name[:-2]}:{fn}'
                todo.append(('r' + u, re.sub(r'\bregister\b', '', t)))
                label['r' + u] = f'{name[:-2]}:{fn} no-register'
    shutil.rmtree(tmpd, ignore_errors=True)
    # Spread the files over three floppies of about equal size.
    parts = {1: [], 2: [], 3: []}
    third = sum(len(t) for _, t in todo) / 3
    acc = 0
    for name, text in todo:
        part = min(int(acc / third) + 1, 3)
        acc += len(text)
        w(f'{d}{part}/src/{name}', text)
        parts[part].append(name)
    w(os.path.join(os.path.dirname(d), 'umsyn', 'runum'), runum(parts, label))

# Remove the results of an earlier run, write the trees, and print their
# sizes, which must fit on a floppy.
def main():
    if len(sys.argv) not in (4, 5):
        raise SystemExit(__doc__)
    src, sysroot, out = sys.argv[1], sys.argv[2], sys.argv[3]
    for sub in ('umsyn', 'umsrc', 'umsrc1', 'umsrc2', 'umsrc3'):
        shutil.rmtree(os.path.join(out, sub), ignore_errors=True)
    synthetic(os.path.join(out, 'umsyn'))
    if len(sys.argv) == 5:
        segldtest(os.path.join(out, 'umsyn'), sys.argv[4])
    sources(src, os.path.join(out, 'umsrc'), sysroot)
    for sub in ('umsyn', 'umsrc1', 'umsrc2', 'umsrc3'):
        tot = 0
        for root, _, files in os.walk(os.path.join(out, sub)):
            tot += sum(os.path.getsize(os.path.join(root, f)) for f in files)
        print(f'{sub}: {tot} bytes')

if __name__ == '__main__':
    main()
