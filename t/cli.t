use v5.44;
use Cwd qw(abs_path getcwd);
use File::Temp qw(tempdir);
use IPC::Run3 qw(run3);
use Test::More;

my $script = abs_path("script/perl-dist");
my $cwd = getcwd();
my $dir = tempdir(CLEANUP => 1);
chdir $dir or die $!;
delete @ENV{qw(VERSION TRIAL GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE)};
$ENV{GIT_CONFIG_GLOBAL} = "$dir/gitconfig";
$ENV{GIT_CONFIG_NOSYSTEM} = 1;
$ENV{GIT_ALLOW_PROTOCOL} = "file";

sub git (@args) {
    run3 ["git", @args], undef, \my $out, \my $err;
    die $err if $?;
    chomp $out;
    return $out;
}

sub cli ($input, @args) {
    run3 [$^X, $script, @args], \$input, \my $out, \my $err;
    return ($?, $out, $err);
}

for my $args (["--help"], ["release", "--help"], ["new", "-h"]) {
    my ($status, $out, $err) = cli("", @$args);
    is $status, 0, "@$args succeeds" or diag $err;
    like $out, qr/^Usage:/, "show usage on stdout";
}
for my $args (["new"], ["release", "extra"], ["unknown"]) {
    my ($status, undef, $err) = cli("", @$args);
    isnt $status, 0, "reject @$args";
    like $err, qr/^Usage:/, "show usage on stderr";
}

git("config", "--global", "user.name", "Test Author");
git("config", "--global", "user.email", 'author@example.org');
git("config", "--global", "github.user", "test");
git("config", "--global", "init.defaultBranch", "main");
git("init", "--bare", "remote.git");
my ($status, undef, $err) = cli("", "new", "Example");
die $err if $status;
chdir "perl-Example" or die $!;
git("remote", "set-url", "origin", "$dir/remote.git");
git("commit", "-m", "Initial commit");
my $initial = git("rev-parse", "HEAD");

for my $input ("", "no\n", "yes") {
    my ($status, undef, $err) = cli($input, "release");
    isnt $status, 0, "cancel on EOF, negative or incomplete input";
    like $err, qr/release cancelled/, "explain cancellation";
    is git("rev-parse", "HEAD"), $initial, "no commit";
    is git("tag"), "", "no tag";
    is git("ls-remote", "origin"), "", "no push";
    like git("diff", "--cached", "--name-only"), qr/^Changes$/m, "keep staged changes";
    git("reset", "--hard", "HEAD");
}

my ($exit, $out, $log) = cli("\n", "release");
is $exit, 0, "Enter confirms the release" or diag $log;
like $out, qr/Changes.*release v0\.0\.1\?/s, "show staged summary and tag before confirmation";
is git("rev-parse", "v0.0.1^{}"), git("rev-parse", "HEAD"), "tag the release commit";
like git("ls-remote", "origin"), qr{refs/tags/v0\.0\.1$}m, "push the tag to the local remote";

chdir $cwd or die $!;
done_testing;
