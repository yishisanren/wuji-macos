#!/usr/bin/perl -p
# The tablet's console log, on standard input, with whole lines. The time stamp of one core can fall into the middle of what another one prints
# ("wuji sleep: roun[  461.660] d 3 cancelled: ..."), and no pattern finds that line: the stamp goes to its front. What two cores have mixed letter by letter stays so.
BEGIN { $stamp = qr/\[ *\d+\.\d{3}\] / }
tr/\r//d; my @at = /$stamp/g; if (@at > 1 || @at && !/^$stamp/) { s/$stamp//g; $_ = $at[0] . $_ }
