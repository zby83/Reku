use v6.d;

my $x = 1;
say $x.raku;
say $*RAKU.compiler;
my $p = Raku.new;
if $*RAKU.name eq 'Rakudo' {
    say 'raku';
}
