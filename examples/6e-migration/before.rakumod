use v6.d;

my $x = 1;
say $x.perl;
say $*PERL.compiler;
my $p = Perl.new;
if $*PERL.name eq 'Rakudo' {
    say 'raku';
}
