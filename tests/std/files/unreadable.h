// Makes reading fail in the files and pipes that a test has open.
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

static inline void make_unreadable(void) {
  // A directory can be opened, but read() refuses it.
  int directory = open("/", O_RDONLY | O_CLOEXEC);
  for (int number = 3; number < 256; number++) {
    struct stat info;
    if (number == directory || fstat(number, &info) != 0) continue;
    if (S_ISREG(info.st_mode) || S_ISFIFO(info.st_mode)) dup2(directory, number);
  }
  close(directory);
}
