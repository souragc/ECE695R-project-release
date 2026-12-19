#!/bin/sh
# Host dry run of the Juliet port in SW mode (no board needed). Run inside WSL:
#   sh /mnt/d/fpga/soc/proj/juliet/host/run.sh
# Copies the app sources to /tmp and removes `pad` from the taglib header there, so
# sizeof(header) is 16 B as on MicroBlaze (on x86-64 `next` is 8 B). Nothing else changes.
# Heap at 0x8400_0000 and stack below bit 27 (host_main.c), so strip() behaves as on the board.
set -e
HERE=$(dirname "$0")
SRC=$HERE/../../software/sw_basline/src
W=/tmp/juliet_host
rm -rf $W && mkdir -p $W
cp -r $SRC/taglib $SRC/juliet $SRC/tag_mode.h $W/
sed -i 's/^\(\s*uint32_t pad;\)/\/\/ \1/' $W/taglib/taglib.h
gcc -O2 -Wall -Wextra -Wno-sign-compare -no-pie -fno-pie -I$HERE/inc -I$W \
    $HERE/host_main.c $W/taglib/taglib.c $W/juliet/*.c -o $W/juliet_host
$W/juliet_host
