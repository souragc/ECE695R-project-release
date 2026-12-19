#!/bin/sh
# Host dry run of the workloads in SW mode (no board needed). Run inside WSL:
#   sh /mnt/d/fpga/soc/proj/workloads_host/run.sh
# Like juliet/host/run.sh: copies the app sources to /tmp and removes `pad` from the taglib
# header there, so sizeof(header) is 16 B as on MicroBlaze. Prints the expected checksums.
set -e
HERE=$(dirname "$0")
SRC=$HERE/../software/sw_basline/src
W=/tmp/workloads_host
rm -rf $W && mkdir -p $W
cp -r $SRC/taglib $SRC/workloads $SRC/tag_mode.h $W/
sed -i 's/^\(\s*uint32_t pad;\)/\/\/ \1/' $W/taglib/taglib.h
HERE=$(cd "$HERE" && pwd)
cd $W && gcc -O2 -w -c $W/workloads/jpeg/*.c
gcc -O2 -Wall -Wextra -Wno-sign-compare -no-pie -fno-pie -I$HERE/../juliet/host/inc -I$W \
    $HERE/host_main.c $W/taglib/taglib.c $W/workloads/trees.c $W/workloads/jpeg_run.c \
    $W/workloads/house_jpg.c *.o -o $W/workloads_host
rm -f *.o
$W/workloads_host
