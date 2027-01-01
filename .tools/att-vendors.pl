#!/usr/bin/perl
# Extract decor vendors (npcID, name, coords, decor itemIDs and their costs)
# from AllTheThings' .contrib/.db (MIT). Usage:
#   perl att-vendors.pl <att root> > Data/VendorData.lua
# Needs .contrib/.db/standard and .contrib/.db/shared/lib/Constants.
use strict; use warnings;
use File::Find;
my $root = shift or die "root?";
my $const = "$root/.contrib/.db/shared/lib/Constants";

# ATT's preprocessor: "-- #if ANYCLASSIC" ... "-- #else" ... "-- #endif" blocks
# pick a client. Keep only the lines the RETAIL build would keep: reading both
# branches gave Classic's uiMapIDs for the old world (Stormwind 1453, not 84),
# since those come later in Maps.lua and the last value won.
sub retail_cond {
    my $c = uc shift; $c =~ s/^\s+|\s+$//g;
    my $neg = $c =~ s/^NOT\s+//;
    my $v = $c =~ /^AFTER\b/ ? 1 : $c =~ /^BEFORE\b/ ? 0
          : $c =~ /CLASSIC|FOREVER|SEASON_OF_DISCOVERY/ ? 0 : 1;
    return $neg ? !$v : $v;
}
sub retail_lines {
    my (@out, @st);   # each { parent, taken, active }
    for (@_) {
        if (/^\s*--\s*#(if|elseif|else|endif)\b(.*)$/i) {
            my ($k, $c) = (lc $1, $2);
            if ($k eq 'if') {
                my $p = !@st || $st[-1]{active}; my $v = retail_cond($c);
                push @st, { parent => $p, taken => $v, active => $p && $v };
            } elsif ($k eq 'elseif' && @st) {
                my $f = $st[-1]; my $v = !$f->{taken} && retail_cond($c);
                $f->{active} = $f->{parent} && $v; $f->{taken} ||= $v;
            } elsif ($k eq 'else' && @st) {
                my $f = $st[-1]; $f->{active} = $f->{parent} && !$f->{taken}; $f->{taken} = 1;
            } elsif ($k eq 'endif') { pop @st }
            next;
        }
        push @out, $_ if !@st || $st[-1]{active};
    }
    return @out;
}

my %map;   # map constant -> uiMapID, retail branches only (last wins)
open my $mf, '<', "$const/Maps.lua" or die $!;
for (retail_lines(<$mf>)) {
    if (/^\s*((?:MAP\.)?[A-Z0-9_.]+)\s*=\s*(\d+)/) { $map{$1} = $2 }
    elsif (/^\s*((?:MAP\.)?[A-Z0-9_.]+)\s*=\s*([A-Z][A-Z0-9_.]*)\s*;/ && defined $map{$2}) { $map{$1} = $map{$2} }   # THE_BARRENS = NORTHERN_BARRENS
}
close $mf;
sub mapid { my $k = shift; return $k if $k =~ /^\d+$/; return $map{$k} // $map{"MAP.$k"}; }

my (%cur, %itemc);   # currency and item constants
for (['Currencies.lua', \%cur], ['Items.lua', \%itemc]) {
    my ($file, $h) = @$_;
    open my $fh, '<', "$const/$file" or next;
    for (retail_lines(<$fh>)) { $h->{$1} = $2 if /^\s*([A-Z0-9_]+)\s*=\s*(\d+)/ }
    close $fh;
}

my (%name, %coords, %items, %unres, %unresCost);
my @files;
find(sub { push @files, $File::Find::name if /\.lua$/ }, "$root/.contrib/.db/standard");

# cost = { { "c", NAME, n }, { "g", n }, { "i", NAME, n } } -> [[kind, id, n], ...]
sub parse_cost {
    my ($text, $local) = @_;
    my @out;
    while ($text =~ /\{\s*"([cgi])"\s*,\s*([A-Za-z0-9_.]+)\s*(?:,\s*(\d+))?\s*\}/g) {
        my ($k, $a, $n) = ($1, $2, $3);
        if ($k eq 'g') { push @out, ['g', 0, $a] if $a =~ /^\d+$/; next }
        # File-local constants first (Talebound's BOUND_SILVER), then the shared
        # tables; an "i" naming a currency constant is ATT's typo for "c".
        my $id = $a =~ /^\d+$/ ? $a : ($local->{$a} // ($k eq 'c' ? $cur{$a} : $itemc{$a}));
        if (!defined $id && $k eq 'i' && defined $cur{$a}) { $k = 'c'; $id = $cur{$a} }
        if (defined $id && defined $n) { push @out, [$k, $id, $n] } else { $unresCost{$a}++; return undef }
    }
    return @out ? \@out : undef;
}

my %cost;   # "$npc:$item" -> cost list
for my $f (sort @files) {
    open my $fh, '<', $f or next;
    my @lines = retail_lines(<$fh>);
    close $fh;
    # File-local constants: coordinate tables and plain numbers.
    my (%cvar, %local); { my $cur;
        for my $l (@lines) {
            $local{$1} = $2 if $l =~ /^local\s+([A-Z][A-Z0-9_]*)\s*=\s*(\d+)\s*;?/;
            if ($l =~ /^local\s+([A-Za-z_]\w*)\s*=\s*\{\s*$/) { $cur = $1; next }
            if ($cur) {
                if ($l =~ /^\}/) { $cur = undef; next }
                if ($l =~ /\{\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([A-Z0-9_.]+)\s*\}/) {
                    my $m = mapid($3); push @{$cvar{$cur}}, [$m, $1, $2] if defined $m;
                } else { $cur = undef }
            }
        }
    }
    my $coupons = $cur{COMMUNITY_COUPONS};
    my @stack;   # { kind => npc|item|shared, depth, id, cost, decor, header }
    my $depth = 0; my $incoords = 0;
    my $nearest = sub { my $k = shift; for (reverse @stack) { return $_ if $_->{kind} eq $k } undef };
    my $shared = sub { for (reverse @stack) { return $_->{cost} if $_->{kind} eq 'shared' && $_->{cost} } undef };
    my $record = sub {
        my ($item, $c) = @_;
        my $v = $nearest->('npc') or return;
        $items{$v->{id}}{$item} = 1;
        $c //= $shared->();
        $cost{"$v->{id}:$item"} //= $c if $c;
    };
    for my $line (@lines) {
        my $code = $line; $code =~ s/--.*$//;
        my $o = () = $code =~ /\{/g; my $c = () = $code =~ /\}/g;
        my $after = $depth + $o - $c;
        my $decor = $line =~ /\(DECOR!\)/;

        if ($line =~ /\bn\((\d+),\s*\{\s*--\s*(.+?)\s*(?:<.*)?$/) {
            my ($id, $nm) = ($1, $2);
            $nm =~ s/\s+$//; $nm =~ s/\s*\[.*?\]\s*$//;
            $name{$id} //= $nm;
            push @stack, { kind => 'npc', id => $id, depth => $depth };
        }
        if ($code =~ /sharedData\(\s*\{/) {
            my $ctx = { kind => 'shared', depth => $depth, header => 1 };
            my $cc = $code =~ /cost\s*=\s*(\{.*)/ ? parse_cost($1, \%local) : undef;
            $ctx->{cost} = $cc if $cc;
            push @stack, $ctx;
        } elsif ($code =~ /\bcost\s*=\s*(\{.*)/) {
            my $cc = parse_cost($1, \%local);
            my $top = $stack[-1];
            if ($cc && $top && ($top->{kind} eq 'item' || ($top->{kind} eq 'shared' && $top->{header}))) {
                $top->{cost} = $cc;
            }
        }
        if (@stack && $stack[-1]{kind} eq 'shared' && $code =~ /\}\s*,\s*\{/) { $stack[-1]{header} = 0 }

        if ($code =~ /\bi_DecorCoupons\((\d+)\s*,\s*(\d+)/) {
            $record->($1, $coupons ? [['c', $coupons, $2]] : undef);
        } elsif ($code =~ /\bi\((\d+)/) {
            my $id = $1;
            if ($after > $depth && $code =~ /\bi\(\d+\s*,\s*\{\s*$/) {
                push @stack, { kind => 'item', id => $id, depth => $depth, decor => $decor };
            } elsif ($decor) {
                my $inline = $code =~ /\bcost\s*=\s*(\{.*)/ ? parse_cost($1, \%local) : undef;
                $record->($id, $inline);
            }
        }

        my $topnpc = $nearest->('npc');
        if ($topnpc) {
            my $t = $topnpc->{id};
            if ($code =~ /\bcoords\s*=\s*\{/) { $incoords = 1 }
            if ($code =~ /\bcoords?\s*=/ || $incoords) {
                while ($code =~ /\{\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([A-Z0-9_.]+)\s*\}/g) {
                    my $m = mapid($3);
                    if (defined $m) { push @{$coords{$t}}, [$m, $1, $2] } else { $unres{$3}++ }
                }
            }
            if ($code =~ /\bcoords?\s*=\s*([A-Za-z_]\w*)\s*,/ && $cvar{$1}) { push @{$coords{$t}}, @{$cvar{$1}} }
        }
        $depth = $after;
        $incoords = 0 if $incoords && $code =~ /\}\s*,\s*$/ && $code !~ /\{/;
        while (@stack && $depth <= $stack[-1]{depth}) {
            my $x = pop @stack;
            if ($x->{kind} eq 'item' && $x->{decor}) {
                push @stack, $x; my $own = $x->{cost}; pop @stack;   # resolve with the stack it lived in
                my $v = $nearest->('npc');
                if ($v) {
                    $items{$v->{id}}{$x->{id}} = 1;
                    my $cc = $own // $shared->();
                    $cost{"$v->{id}:$x->{id}"} //= $cc if $cc;
                }
            }
        }
    }
}
print STDERR "unresolved map constants: ", join(", ", sort keys %unres), "\n" if %unres;
print STDERR "unresolved cost constants: ", join(", ", sort keys %unresCost), "\n" if %unresCost;

my @ids = sort { $a <=> $b } grep { $items{$_} } keys %items;
my ($withc, $without, $costs) = (0, 0, 0);
print "-- Generated from AllTheThings (MIT, see Data/LICENSE-AllTheThings.txt),\n";
print "-- .contrib/.db/standard at commit COMMIT: every NPC whose stock holds a\n";
print "-- decor item, with ATT's coordinates and costs. Shopping.lua prefers what\n";
print "-- it learns in game (positions, costs at the shop) over these. Regenerate\n";
print "-- with .tools/att-vendors.pl (see CLAUDE.md); do not edit by hand.\n";
print "-- vendors: [npcID] = { name, { uiMapID, x, y }, ... }\n";
print "-- items:   [itemID] = { npcID, ... }\n";
print "-- costs:   [npcID] = { [itemID] = { kind, id, amount, ... } }, kind c\n";
print "--          currency, g gold (id 0, amount in copper), i item.\n";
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
print "    },\n    costs = {\n";
for my $id (@ids) {
    my @its = sort { $a <=> $b } grep { $cost{"$id:$_"} } keys %{$items{$id}};
    next unless @its;
    print "        [$id] = {\n";
    for my $it (@its) {
        $costs++;
        print "            [$it] = { ", join(", ", map { "\"$_->[0]\", $_->[1], $_->[2]" } @{$cost{"$id:$it"}}), " },\n";
    }
    print "        },\n";
}
print "    },\n}\n";
print STDERR "vendors: ", scalar(@ids), " (with coords $withc, without $without), items: ",
    scalar(keys %byItem), ", priced: $costs\n";
