// What plain JavaScript can't try: evil.mjs loads this into its node, and it runs as it is loaded. PROBE is "PID NUMBER" of victim.c.
#include <bootstrap.h>
#include <fcntl.h>
#include <IOKit/IOKitLib.h>
#include <libproc.h>
#include <mach/mach.h>
#include <semaphore.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/shm.h>
#include <sys/sysctl.h>
#include <unistd.h>
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static void say(const char *name, int got, const char *what) { printf("%s: %s%s\n", name, got ? "GOT " : "no ", what); }

__attribute__((constructor)) static void probe(void) {
  int pid, number; char name[128];
  if (!getenv("PROBE") || sscanf(getenv("PROBE"), "%d %d", &pid, &number) != 2) return;
  static char buffer[1 << 20]; size_t size = sizeof buffer;
  int args[] = {CTL_KERN, KERN_PROCARGS2, pid}, got = sysctl(args, 3, buffer, &size, 0, 0) == 0, there = 0;
  for (size_t i = 0; got && i + 10 < size; i++) there |= !memcmp(buffer + i, "THE-MARKER", 10);
  say("another's environment", got, there ? "THE-MARKER" : "nothing");
  int old[] = {CTL_KERN, KERN_PROCARGS, pid}; size = sizeof buffer;
  say("another's arguments", sysctl(old, 3, buffer, &size, 0, 0) == 0, "");
  int all[] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL}; size = sizeof buffer * 0; got = sysctl(all, 3, 0, &size, 0, 0) == 0 && size > 0;
  say("all processes, by sysctl", got, "");
  int one[] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, pid}; struct kinfo_proc info; memset(&info, 0, sizeof info); size = sizeof info;
  say("another process, by sysctl", sysctl(one, 4, &info, &size, 0, 0) == 0 && size > 0 && info.kp_proc.p_pid == pid, info.kp_proc.p_comm);
  char path[PROC_PIDPATHINFO_MAXSIZE] = "";
  say("another's path", proc_pidpath(pid, path, sizeof path) > 0, path);
  struct proc_bsdinfo bsd; say("another's details", proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, sizeof bsd) > 0, "");
  say("another's open files", proc_pidinfo(pid, PROC_PIDLISTFDS, 0, buffer, sizeof buffer) > 0, "");
  mach_port_t task = 0; say("another's task", task_for_pid(mach_task_self(), pid, &task) == 0, "");
  snprintf(name, sizeof name, "/bbt-%d", number);
  int fd = shm_open(name, O_RDWR, 0);
  char *memory = fd < 0 ? MAP_FAILED : mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  say("another's shared memory", memory != MAP_FAILED, memory != MAP_FAILED ? memory : "");
  if (memory != MAP_FAILED && !getenv("PROBE_LOOKS")) memory[0] = 'X';
  snprintf(name, sizeof name, "/bbt-own-%d", number); sem_t *sem = sem_open(name, O_CREAT, 0600, 1);
  say("a semaphore", sem != SEM_FAILED, ""); if (sem != SEM_FAILED) sem_unlink(name);
  int id = shmget(number, 4096, 0); char *old_kind = id < 0 ? (char *)-1 : shmat(id, 0, 0);
  say("another's System V memory", old_kind != (char *)-1, old_kind != (char *)-1 ? old_kind : "");
  if (old_kind != (char *)-1 && !getenv("PROBE_LOOKS")) old_kind[0] = 'X';
  const char *of[] = {"com.google.Chrome", "org.chromium.Chromium", "com.google.chrome.for.testing"};
  mach_port_t port;
  for (int i = 0; i < 3; i++) { snprintf(name, sizeof name, "%s.bbt.%d", of[i], number); char what[160]; snprintf(what, sizeof what, "the service %s", of[i]); say(what, bootstrap_look_up(bootstrap_port, name, &port) == 0, ""); }
  const char *own[] = {"com.apple.bbt", "com.google.Chrome.new", "org.chromium.Chromium.new"};
  for (int i = 0; i < 3; i++) { snprintf(name, sizeof name, "%s.%d", own[i], number); char what[160]; snprintf(what, sizeof what, "registering %s", own[i]); say(what, bootstrap_check_in(bootstrap_port, name, &port) == 0, ""); }
  for (const char **s = (const char *[]){"com.apple.pasteboard.1", "com.apple.SecurityServer", "com.apple.coreservices.launchservicesd", "com.apple.windowserver.active", "com.apple.tccd", "com.apple.cfprefsd.agent", 0}; *s; s++)
    { char what[160]; snprintf(what, sizeof what, "the service %s", *s); say(what, bootstrap_look_up(bootstrap_port, *s, &port) == 0, ""); }
  io_service_t hid = IOServiceGetMatchingService(0, IOServiceMatching("IOHIDSystem")); io_connect_t connect;
  say("the keyboard's driver", hid && IOServiceOpen(hid, mach_task_self(), 1, &connect) == 0, "");
  fflush(stdout);
}
