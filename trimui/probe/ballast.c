// ballast: make a 3 GB dev unit look like a 1 GB retail unit, for benchmarks and compatibility runs.
//
//   ballast [-t TARGET_KB] [-m MIN_FREE_KB] [-p PIDFILE]
//
// Locks MemTotal - TARGET_KB of RAM (mlock, so it can't be swapped to zram) and fills it with
// pseudo-random data (so nothing can compress or merge it, should it ever be unlocked). With -m, also
// sets /proc/sys/vm/min_free_kbytes to the retail value and restores the old one on exit. Holds until
// SIGTERM / SIGINT, then frees everything. Prints the resulting MemTotal-equivalent and MemAvailable.
//
// There's no memory cgroup on this kernel, and mem= on the command line means touching the boot env.
// TARGET_KB defaults to 1000000 (a 1 GB unit after kernel reservations); set it to the retail MemTotal.
#include <errno.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

static volatile sig_atomic_t g_stop;
static void on_signal(int sig) { (void)sig; g_stop = 1; }

static long meminfo_kb(const char *key) {
	FILE *f = fopen("/proc/meminfo", "r");
	if (!f) return -1;
	char line[256];
	long v = -1;
	size_t n = strlen(key);
	while (fgets(line, sizeof(line), f)) {
		if (strncmp(line, key, n) == 0 && line[n] == ':') {
			v = strtol(line + n + 1, NULL, 10);
			break;
		}
	}
	fclose(f);
	return v;
}

static long read_long(const char *path) {
	FILE *f = fopen(path, "r");
	if (!f) return -1;
	long v = -1;
	if (fscanf(f, "%ld", &v) != 1) v = -1;
	fclose(f);
	return v;
}

static int write_long(const char *path, long v) {
	FILE *f = fopen(path, "w");
	if (!f) return -1;
	int ok = fprintf(f, "%ld\n", v) > 0;
	return (fclose(f) == 0 && ok) ? 0 : -1;
}

int main(int argc, char **argv) {
	long target_kb = 1000000, min_free_kb = -1;
	const char *pidfile = NULL;
	int opt;
	while ((opt = getopt(argc, argv, "t:m:p:")) != -1) {
		switch (opt) {
		case 't': target_kb = atol(optarg); break;
		case 'm': min_free_kb = atol(optarg); break;
		case 'p': pidfile = optarg; break;
		default:
			fprintf(stderr, "usage: %s [-t TARGET_KB] [-m MIN_FREE_KB] [-p PIDFILE]\n", argv[0]);
			return 2;
		}
	}

	const long total_kb = meminfo_kb("MemTotal");
	if (total_kb <= 0) { fprintf(stderr, "ballast: can't read MemTotal\n"); return 1; }
	const long lock_kb = total_kb - target_kb;
	if (lock_kb <= 0) {
		fprintf(stderr, "ballast: MemTotal %ld kB is already at or below %ld kB, nothing to do\n", total_kb, target_kb);
		return 1;
	}

	struct sigaction sa;
	memset(&sa, 0, sizeof(sa));
	sa.sa_handler = on_signal;
	sigaction(SIGTERM, &sa, NULL);
	sigaction(SIGINT, &sa, NULL);
	sigaction(SIGHUP, &sa, NULL);

	// Lock and fill in 64 MB chunks, so a failure part way leaves a clear message and nothing half-done.
	const size_t chunk = 64u << 20;
	const size_t bytes = (size_t)lock_kb * 1024;
	const size_t nchunks = (bytes + chunk - 1) / chunk;
	void **chunks = calloc(nchunks, sizeof(void *));
	if (!chunks) return 1;
	uint64_t x = 0x9E3779B97F4A7C15ull ^ (uint64_t)getpid();
	size_t locked = 0;
	for (size_t i = 0; i < nchunks && !g_stop; i++) {
		size_t len = (i == nchunks - 1) ? bytes - i * chunk : chunk;
		void *p = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
		if (p == MAP_FAILED) { fprintf(stderr, "ballast: mmap: %s\n", strerror(errno)); g_stop = 1; break; }
		uint64_t *w = p;
		for (size_t j = 0; j < len / 8; j++) {
			x ^= x << 13; x ^= x >> 7; x ^= x << 17;
			w[j] = x;
		}
		if (mlock(p, len) != 0) {
			fprintf(stderr, "ballast: mlock: %s\n", strerror(errno));
			munmap(p, len);
			g_stop = 1;
			break;
		}
		chunks[i] = p;
		locked += len;
	}
	if (g_stop) {
		fprintf(stderr, "ballast: stopped after locking %zu MB of %zu MB\n", locked >> 20, bytes >> 20);
		return 1;
	}

	long old_min_free = -1;
	if (min_free_kb > 0) {
		old_min_free = read_long("/proc/sys/vm/min_free_kbytes");
		if (write_long("/proc/sys/vm/min_free_kbytes", min_free_kb) != 0)
			fprintf(stderr, "ballast: can't set min_free_kbytes: %s\n", strerror(errno));
	}
	if (pidfile) {
		FILE *f = fopen(pidfile, "w");
		if (f) { fprintf(f, "%d\n", (int)getpid()); fclose(f); }
	}
	printf("ballast: locked %ld kB; MemTotal %ld kB -> effective %ld kB, MemAvailable now %ld kB, min_free_kbytes %ld\n",
		lock_kb, total_kb, total_kb - lock_kb, meminfo_kb("MemAvailable"), read_long("/proc/sys/vm/min_free_kbytes"));
	fflush(stdout);

	while (!g_stop) pause();

	if (old_min_free > 0) write_long("/proc/sys/vm/min_free_kbytes", old_min_free);
	if (pidfile) unlink(pidfile);
	// Exit frees and unlocks everything.
	return 0;
}
