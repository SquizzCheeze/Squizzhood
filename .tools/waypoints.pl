#!/usr/bin/perl
# Builds Data/PortalData.lua from the game client's own travel graph: the
# DB2 tables Blizzard's quest routing reads ("Take the portal from Orgrimmar
# to Dalaran"). Exported as CSV from wago.tools:
#   WaypointNode, WaypointEdge, WaypointSafeLocs, PlayerCondition,
#   ModifierTree, ChrRaces
# usage: perl .tools/waypoints.pl <dir with those CSVs> <build> > Data/PortalData.lua
use strict;
use warnings;

my ($dir, $build) = @ARGV;
die "usage: waypoints.pl <csv dir> <build>\n" unless $dir && $build;

sub rows {
    my ($f) = @_;
    open my $h, "<", "$dir/$f.csv" or die "$f: $!";
    my $hd = <$h>;
    $hd =~ s/\r?\n//;
    my @c = split /,/, $hd;
    my @r;
    while (my $l = <$h>) {
        # A quoted field can hold line breaks: read on until the quotes pair up.
        while ((($l =~ tr/"//) % 2) && !eof($h)) { $l .= <$h> }
        $l =~ s/\r?\n\z//;
        my @x;
        while ($l =~ /\G(?:"((?:[^"]|"")*)"|([^,]*))(,|\z)/gs) {
            my $v = defined $1 ? $1 : $2;
            $v =~ s/""/"/g if defined $1;
            push @x, $v;
            last if !defined $3 or $3 eq "";
        }
        my %r;
        @r{@c} = @x;
        push @r, \%r;
    }
    return \@r;
}

my $nodes = rows("WaypointNode");
my $edges = rows("WaypointEdge");
my %loc   = map { $_->{ID} => $_ } @{ rows("WaypointSafeLocs") };
my %pc    = map { $_->{ID} => $_ } @{ rows("PlayerCondition") };
my $mtRows = rows("ModifierTree");
my %mt    = map { $_->{ID} => $_ } @$mtRows;
my %kids;
push @{ $kids{ $_->{Parent} } }, $_->{ID} for grep { $_->{Parent} } @$mtRows;
my @races = grep { defined $_->{PlayableRaceBit} && $_->{PlayableRaceBit} >= 0 } @{ rows("ChrRaces") };

sub num { my $v = shift; return defined $v && $v ne "" ? $v + 0 : 0 }
sub lstr {
    my $s = shift;
    $s =~ s/\\/\\\\/g;
    $s =~ s/"/\\"/g;
    return "\"$s\"";
}

# ---------------------------------------------------------------- nodes
my (%keepNode, @nodeOut);
for my $n (@$nodes) {
    my $name = $n->{Name_lang} // "";
    next if $name =~ /\[DNT/i or $name eq "";
    my $flags = num($n->{Flags});
    my $l = $loc{ $n->{SafeLocID} };
    my $spellNode = ($flags & 8) ? 1 : 0;      # "Create a portal to ...": cast from anywhere
    next unless $l or $spellNode;
    $keepNode{ $n->{ID} } = 1;
    my $pos = $l ? sprintf("%d, %.1f, %.1f", num($l->{MapID}), num($l->{Pos_0}), num($l->{Pos_1})) : "nil, nil, nil";
    push @nodeOut, sprintf("    [%d] = { %d, %s, %d, %s },", $n->{ID}, num($n->{Type}) + ($spellNode ? 10 : 0),
        $pos, num($n->{PlayerConditionID}), lstr($name));
}

# ---------------------------------------------------------------- edges
my @edgeOut;
for my $e (@$edges) {
    next unless $keepNode{ $e->{Start} } and $keepNode{ $e->{End} };
    my @f = grep { /^Field_/ } keys %$e;
    my $cost = @f ? num($e->{ $f[0] }) : 30;
    push @edgeOut, sprintf("%d, %d, %d, %d,", $e->{Start}, $e->{End}, $cost, num($e->{PlayerConditionID}));
}

# ---------------------------------------------------------------- conditions
my (%wantCond, %wantTree);
$wantCond{ $_->{PlayerConditionID} } = 1 for grep { num($_->{PlayerConditionID}) } grep { $keepNode{ $_->{ID} } } @$nodes;
$wantCond{ $_->{PlayerConditionID} } = 1 for grep { num($_->{PlayerConditionID}) } @$edges;

sub list {
    my ($c, $field, $logic) = @_;
    my @ids = map { num($c->{"${field}_$_"}) } 0 .. 3;
    return undef unless grep { $_ } @ids;
    return sprintf("{ %d, %s }", num($c->{$logic}), join(", ", @ids));
}

sub raceList {
    my ($c) = @_;
    my $lo = num($c->{RaceMasks_0}) & 0xFFFFFFFF;
    my $hi = num($c->{RaceMasks_1}) & 0xFFFFFFFF;
    return undef if $lo == 0 && $hi == 0;
    return undef if $lo == 0xFFFFFFFF && $hi == 0xFFFFFFFF;   # every race
    my @ids;
    for my $r (@races) {
        my $bit = num($r->{PlayableRaceBit});
        my $on = $bit < 32 ? ($lo >> $bit) & 1 : ($hi >> ($bit - 32)) & 1;
        push @ids, $r->{ID} if $on;
    }
    return "{ " . join(", ", sort { $a <=> $b } @ids) . " }";
}

my @condOut;
my @queue = keys %wantCond;
my %doneCond;
sub walkTree {
    my $id = shift;
    return if !$id or $wantTree{$id};
    $wantTree{$id} = 1;
    my $m = $mt{$id} or return;
    push @queue, num($m->{Asset}) if num($m->{Type}) == 2;      # PlayerMeetsCondition
    walkTree(num($m->{Asset})) if num($m->{Type}) == 73;          # another tree
    walkTree($_) for @{ $kids{$id} || [] };
}
while (my $id = shift @queue) {
    next if $doneCond{$id}++;
    my $c = $pc{$id} or next;
    my @f;
    my $r = raceList($c);
    push @f, "race = $r" if $r;
    push @f, sprintf("class = %d", num($c->{ClassMask})) if num($c->{ClassMask});
    push @f, sprintf("minLevel = %d", num($c->{MinLevel})) if num($c->{MinLevel}) > 1;
    my %lists = (quests => [ "PrevQuestID", "PrevQuestLogic" ], onQuests => [ "CurrQuestID", "CurrQuestLogic" ],
        spells => [ "SpellID", "SpellLogic" ], auras => [ "AuraSpellID", "AuraSpellLogic" ],
        ach => [ "Achievement", "AchievementLogic" ]);
    for my $k (sort keys %lists) {
        my $l = list($c, @{ $lists{$k} });
        push @f, "$k = $l" if $l;
    }
    if (num($c->{ModifierTreeID})) {
        push @f, sprintf("tree = %d", num($c->{ModifierTreeID}));
        walkTree(num($c->{ModifierTreeID}));
    }
    push @condOut, sprintf("    [%d] = { %s },", $id, join(", ", @f)) if @f;
}

my @treeOut;
for my $id (sort { $a <=> $b } keys %wantTree) {
    my $m = $mt{$id} or next;
    my @k = @{ $kids{$id} || [] };
    push @treeOut, sprintf("    [%d] = { %d, %d, %d, %d, %d%s },", $id, num($m->{Operator}), num($m->{Amount}),
        num($m->{Type}), num($m->{Asset}), num($m->{SecondaryAsset}), @k ? ", " . join(", ", sort { $a <=> $b } @k) : "");
}

# ---------------------------------------------------------------- write
print <<"EOF";
-- Data/PortalData.lua
-- GENERATED by .tools/waypoints.pl from the game client's own travel graph
-- (the WaypointNode / WaypointEdge / WaypointSafeLocs DB2 tables Blizzard's
-- quest routing reads, with PlayerCondition / ModifierTree / ChrRaces for
-- who may use each step), build $build, via wago.tools. Do not edit by hand.
--
-- nodes[id] = { type, instance, worldX, worldY, conditionID, text }
--   type 0 a point on the way, 1 where you take a portal, 2 where you
--   arrive, 11 a portal you cast yourself (no place: from anywhere)
-- edges = flat { from, to, seconds, conditionID, ... }
-- conds[id] = { race = {raceIDs}, class = mask, minLevel, quests/onQuests/
--   spells/auras/ach = { logic, id, id, id, id }, tree = modifierTreeID }
-- trees[id] = { operator, amount, type, asset, secondaryAsset, child... }

local _, ns = ...
ns.PortalData = {
build = "$build",
nodes = {
EOF
print "$_\n" for @nodeOut;
print "},\nedges = {\n";
print "    $_\n" for @edgeOut;
print "},\nconds = {\n";
print "$_\n" for @condOut;
print "},\ntrees = {\n";
print "$_\n" for @treeOut;
print "},\n}\n";
printf STDERR "nodes %d, edges %d, conditions %d, trees %d\n", scalar @nodeOut, scalar @edgeOut, scalar @condOut, scalar @treeOut;
