: Build Lantern Line with Coherent cc. Run with: sh build.sh
: The compiler output goes to cc.log.
echo "== cc" >cc.log
cc -O -i lantern.c levels.c gfx.c gk.c >>cc.log 2>&1
echo "cc status $?" >>cc.log
mv l.out lantern
ls -l lantern >>cc.log 2>&1
echo "== done" >>cc.log
echo "== mb" >>cc.log
cc -O mb.c >>cc.log 2>&1
echo "cc status $?" >>cc.log
mv l.out mb
