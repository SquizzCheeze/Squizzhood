#!/usr/bin/perl
# Extract decor vendors (npcID, name, coords, decor itemIDs) from AllTheThings'
# .contrib/.db (MIT). Usage: perl att-vendors.pl <att root> > out.lua
use strict; use warnings;
use File::Find;
my $root = shift or die "root?";
my %map;   # constant name -> uiMapID, assigned in file order (last wins)
open my $mf, '<', "$root/.contrib/.db/shared/lib/Constants/Maps.lua" or die $!;
while (<$mf>) {
    next unless /^\s*((?:MAP\.)?[A-Z0-9_.]+)\s*=\s*(\d+)/;
    my ($k, $v) = ($1, $2);
    $map{$k} = $v;
}
close $mf;
sub mapid { my $k = shift; return $k if $k =~ /^\d+$/; return $map{$k} // $map{"MAP.$k"}; }

my (%name, %coords, %items, %unres);
my @files;
find(sub { push @files, $File::Find::name if /\.lua$/ }, "$root/.contrib/.db/standard");
for my $f (sort @files) {
    open my $fh, '<', $f or next;
    # File-local coordinate tables: local NAME = { { x, y, MAP }, ... }
    my %cvar; { my $cur;
        open my $pre, '<', $f or next;
        while (my $l = <$pre>) {
            if ($l =~ /^local\s+([A-Za-z_]\w*)\s*=\s*\{\s*$/) { $cur = $1; next }
            if ($cur) {
                if ($l =~ /^\}/) { $cur = undef; next }
                if ($l =~ /\{\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([A-Z0-9_.]+)\s*\}/) {
                    my $m = mapid($3); push @{$cvar{$cur}}, [$m, $1, $2] if defined $m;
                } else { $cur = undef }
            }
        }
        close $pre;
    }
    my @stack; my $depth = 0; my $incoords = 0;
    while (my $line = <$fh>) {
        my $code = $line; $code =~ s/--.*$//;
        if ($line =~ /\bn\((\d+),\s*\{\s*--\s*(.+?)\s*(?:<.*)?$/) {
            my ($id, $nm) = ($1, $2);
            $nm =~ s/\s+$//; $nm =~ s/\s*\[.*?\]\s*$//;
            $name{$id} //= $nm;
            push @stack, { id => $id, depth => $depth };
        }
        my $top = @stack ? $stack[-1]{id} : undef;
        if ($top) {
            if ($code =~ /\bcoords\s*=\s*\{/) { $incoords = 1 }
            if ($code =~ /\bcoords?\s*=/ || $incoords) {
                while ($code =~ /\{\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([A-Z0-9_.]+)\s*\}/g) {
                    my $m = mapid($3);
                    if (defined $m) { push @{$coords{$top}}, [$m, $1, $2] } else { $unres{$3}++ }
                }
            }
            if ($code =~ /\bcoords?\s*=\s*([A-Za-z_]\w*)\s*,/ && $cvar{$1}) { push @{$coords{$top}}, @{$cvar{$1}} }
            if ($line =~ /\bi\((\d+)[,)].*\(DECOR!\)/) { $items{$top}{$1} = 1 }
            if ($code =~ /\bi_DecorCoupons\((\d+)/) { $items{$top}{$1} = 1 }
        }
        my $o = () = $code =~ /\{/g; my $c = () = $code =~ /\}/g;
        $depth += $o - $c;
        $incoords = 0 if $incoords && $code =~ /\}\s*,\s*$/ && $code !~ /\{/;
        while (@stack && $depth <= $stack[-1]{depth}) { pop @stack }
    }
    close $fh;
}
print STDERR "unresolved map constants: ", join(", ", sort keys %unres), "\n" if %unres;
my @ids = sort { $a <=> $b } grep { $items{$_} } keys %items;
my ($withc, $without) = (0, 0);
print "-- Generated from AllTheThings (MIT, see Data/LICENSE-AllTheThings.txt).\n";
print "-- [npcID] = { name, { uiMapID, x, y }, ... }, then itemID -> npcIDs.\n";
print "local _, ns = ...\nns.VendorData = {\n    vendors = {\n";
for my $id (@ids) {
    my %seen; my @c = grep { !$seen{"$_->[0]:$_->[1]:$_->[2]"}++ } @{$coords{$id} || []};
    @c ? $withc++ : $without++;
    (my $nm = $name{$id}) =~ s/(["])/\\$1/g;
    print "        [$id] = { \"$nm\"", (map { ", { $_->[0], $_->[1], $_->[2] }" } @c), " },\n";
}
print "    },\n    items = {\n";
my %byItem;
for my $id (@ids) { push @{$byItem{$_}}, $id for keys %{$items{$id}} }
for my $it (sort { $a <=> $b } keys %byItem) {
    print "        [$it] = { ", join(", ", @{$byItem{$it}}), " },\n";
}
print "    },\n}\n";
print STDERR "vendors: ", scalar(@ids), " (with coords $withc, without $without), items: ", scalar(keys %byItem), "\n";
