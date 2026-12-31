use v5.44;
use CPAN::Meta;
use Cwd qw(abs_path getcwd);
use File::Temp qw(tempdir);
use IPC::Run3 qw(run3);
use Test::More;

my $script = abs_path("script/perl-dist");
my $cwd = getcwd();
END { chdir $cwd or die $! }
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

for my $args (["--ye"], ["--version", "broken"], ["--trailer", "--yes"]) {
    my ($status) = cli("\n", "release", @$args);
    isnt $status, 0, "reject @$args";
    is git("status", "--porcelain"), "", "invalid options leave files untouched";
}

{
    mkdir "maint" or die $!;
    open my $fh, ">", "maint/perl-dist-config.pl" or die $!;
    say $fh 'return { before_release => sub { die "hook rejected release\n" } };';
    close $fh or die $!;
    git("add", "maint/perl-dist-config.pl");
    my ($status, undef, $err) = cli("", "release", "--yes");
    isnt $status, 0, "a failing hook stops --yes";
    like $err, qr/hook rejected release/, "report hook failure";
    is git("rev-parse", "HEAD"), $initial, "hook runs before commit";
    git("reset", "--hard", "HEAD");
}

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

{
    my $author = 'Co-authored-by: Example <example@example.org>';
    my ($status, $out, $err) = cli("", "release", "--yes", "--no-push",
        "--version", "v2.0.0", "--trial", "--no-trial", "--trailer", $author,
        "--trailer", "Reviewed-by: Reviewer");
    is $status, 0, "release without stdin" or diag $err;
    unlike $out, qr/Press Enter/, "skip confirmation";
    is git("log", "-1", "--format=%B"), "v2.0.0\n\n$author\nReviewed-by: Reviewer\n",
        "append both trailers to the release commit";
    is git("tag"), "v2.0.0", "--no-trial cancels an earlier --trial";
    is git("ls-remote", "origin"), "", "keep commit and tag local";
    git("tag", "-d", "v2.0.0");
    git("reset", "--hard", $initial);
}

{
    my ($status, undef, $err) = cli("", "release", "-y", "--no-push", "--trial", "--version=v1.0.0");
    is $status, 0, "prepare a trial release" or diag $err;
    is git("tag"), "v1.0.0-TRIAL", "trial tag uses the requested version";
    is CPAN::Meta->load_file("META.json")->release_status, "testing", "trial metadata";
    git("tag", "-d", "v1.0.0-TRIAL");
    git("reset", "--hard", $initial);
}

local $ENV{VERSION} = "v1.0.0";
local $ENV{TRIAL} = 1;
my ($exit, $out, $log) = cli("\n", "release");
is $exit, 0, "Enter confirms the release" or diag $log;
is git("tag"), "v0.0.1", "ignore VERSION and TRIAL from the environment";
is CPAN::Meta->load_file("META.json")->release_status, "stable", "stable by default";
is git("log", "-1", "--format=%B"), "v0.0.1\n", "default commit message is the tag name";
like $out, qr/Changes.*release v0\.0\.1\?/s, "show staged summary and tag before confirmation";
is git("rev-parse", "v0.0.1^{}"), git("rev-parse", "HEAD"), "tag the release commit";
like git("ls-remote", "origin"), qr{refs/tags/v0\.0\.1$}m, "push the tag to the local remote";

done_testing;
