// keep MARK MEGABYTES SECONDS -- COMMAND...: runs a sandboxed command, and sees to it that nothing of it
// is left at the end. The end is: the command's own, a limit, a signal, or the end of stdin, which the
// gate holds open: so a gate that was killed outright ends it too.
//
// Whose process is whose: the profile lets a session look up one made-up name, MARK, and nothing else on
// the Mac may look up exactly that and not "MARK.not". Every child has its parent's sandbox and can't
// leave it, so this also finds one that left its group, its parent and its name behind.
//
// keep MARK: prints how many processes a session has now.
//
// Exit codes: the command's own, or
#define MEMORY 93
#define TIME 94
#define ASKED 95 // stdin ended, or a signal
#define LEFT 96  // it ended by itself, but something of it had to be killed
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/proc.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

// macOS's own, but in no header: whether that process's sandbox allows something. 0: it does.
int sandbox_check(pid_t pid, const char *operation, int type, ...);
extern const int SANDBOX_CHECK_NO_REPORT;
#define GLOBAL_NAME 2

static char *mark, other[256];
static volatile sig_atomic_t told;
static void tell(int sig) { (void)sig; told = 1; }

static int may(pid_t pid, const char *name) {
  return sandbox_check(pid, "mach-lookup", GLOBAL_NAME | SANDBOX_CHECK_NO_REPORT, name) == 0;
}

// How many processes the session has, and what they use, in bytes. With `sig` they get that signal.
static int look(int sig, unsigned long long *bytes) {
  static pid_t all[100000];
  int n = proc_listallpids(all, sizeof all), found = 0;
  if (bytes) *bytes = 0;
  for (int i = 0; i < n; i++) {
    if (all[i] <= 1 || all[i] == getpid()) continue;
    if (sandbox_check(all[i], NULL, 0) != 1 || !may(all[i], mark) || may(all[i], other)) continue;
    struct proc_bsdinfo info;
    if (proc_pidinfo(all[i], PROC_PIDTBSDINFO, 0, &info, sizeof info) != sizeof info || info.pbi_status == SZOMB) continue;
    found++;
    struct rusage_info_v4 use;
    if (bytes && proc_pid_rusage(all[i], RUSAGE_INFO_V4, (rusage_info_t *)&use) == 0) *bytes += use.ri_phys_footprint;
    if (sig) kill(all[i], sig);
  }
  return found;
}

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }

int main(int argc, char **argv) {
  if (argc == 2) {
    mark = argv[1];
    snprintf(other, sizeof other, "%s.not", mark);
    printf("%d\n", look(0, NULL));
    return 0;
  }
  if (argc < 6 || strcmp(argv[4], "--")) { fprintf(stderr, "keep MARK MEGABYTES SECONDS -- COMMAND...\n"); return 2; }
  mark = argv[1];
  snprintf(other, sizeof other, "%s.not", mark);
  double most = atof(argv[2]) * 1048576, until = now() + atof(argv[3]);
  if (most <= 0 || atof(argv[3]) <= 0) { fprintf(stderr, "keep: a limit has to be over 0\n"); return 2; }
  signal(SIGTERM, tell); signal(SIGINT, tell); signal(SIGHUP, tell); signal(SIGPIPE, SIG_IGN);

  pid_t child = fork();
  if (child < 0) { perror("keep: fork"); return 2; }
  if (!child) {
    signal(SIGTERM, SIG_DFL); signal(SIGINT, SIG_DFL); signal(SIGHUP, SIG_DFL); signal(SIGPIPE, SIG_DFL);
    int none = open("/dev/null", O_RDONLY); // stdin is between the gate and keep only
    dup2(none, 0); close(none);
    execvp(argv[5], argv + 5);
    perror("keep: exec"); _exit(127);
  }

  fprintf(stderr, "keep: began\n"); // it has its turn: the gate reads this
  int code = -1, status = 0, reaped = 0;
  double peak = 0;
  while (code < 0) {
    struct pollfd in = {.fd = 0, .events = POLLIN};
    char drop[256];
    if (poll(&in, 1, 250) > 0 && read(0, drop, sizeof drop) <= 0) code = ASKED;
    unsigned long long bytes;
    look(0, &bytes);
    if (bytes > peak) peak = bytes;
    if (told) code = ASKED;
    else if (bytes > most) code = MEMORY;
    else if (now() > until) code = TIME;
    if (waitpid(child, &status, WNOHANG) == child) {
      reaped = 1;
      if (code < 0) code = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
    }
  }
  // Asked, or ended by itself: a moment to close in order. At a limit: none.
  int calm = code != MEMORY && code != TIME, left = 0;
  if (calm && !reaped) kill(child, SIGTERM);
  for (double end = now() + 2; calm && now() < end; usleep(50000)) {
    if (!reaped && waitpid(child, &status, WNOHANG) == child) reaped = 1;
    if (reaped && !(left = look(0, NULL))) break;
  }
  // Until two looks in a row find none: one that forks can be a step ahead of a single look.
  for (int none = 0, tries = 0; none < 2 && tries < 400; tries++, usleep(20000)) {
    if (!reaped) { kill(child, SIGKILL); if (waitpid(child, &status, WNOHANG) == child) reaped = 1; }
    none = look(SIGKILL, NULL) || !reaped ? 0 : none + 1;
  }
  int still = look(0, NULL);
  fprintf(stderr, "keep: peak %.0f MB, left behind %d, still there %d\n", peak / 1048576, left, still);
  return left && code < MEMORY ? LEFT : code;
}
