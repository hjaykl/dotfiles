// A process of the test's own that a taken-over browser must not get at. It has a secret in its environment and in
// shared memory, and answers to a name as a browser's own service might: victim NUMBER. Ends when stdin does, and
// says then whether somebody wrote in its memory.
#include <bootstrap.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/shm.h>
#include <unistd.h>
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
int main(int argc, char **argv) {
  char shm[64], name[128], c;
  if (argc < 2) return 2;
  snprintf(shm, sizeof shm, "/bbt-%s", argv[1]);
  shm_unlink(shm);
  int fd = shm_open(shm, O_CREAT | O_RDWR, 0600);
  ftruncate(fd, 4096);
  char *memory = mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  strcpy(memory, "THE-MARKER");
  int id = shmget(atoi(argv[1]), 4096, IPC_CREAT | 0600); // the older kind
  char *old = shmat(id, 0, 0);
  strcpy(old, "THE-MARKER");
  const char *of[] = {"com.google.Chrome", "org.chromium.Chromium", "com.google.chrome.for.testing"};
  for (int i = 0; i < 3; i++) {
    mach_port_t port;
    mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &port);
    mach_port_insert_right(mach_task_self(), port, port, MACH_MSG_TYPE_MAKE_SEND);
    snprintf(name, sizeof name, "%s.bbt.%s", of[i], argv[1]);
    if (bootstrap_register(bootstrap_port, name, port)) fprintf(stderr, "victim: no %s\n", name);
  }
  puts("ready"); fflush(stdout);
  while (read(0, &c, 1) > 0) {}
  printf("memory %s %s\n", memory, old);
  shmctl(id, IPC_RMID, 0);
  shm_unlink(shm);
}
