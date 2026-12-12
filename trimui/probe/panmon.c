// panmon: watch which fb0 buffer the panel scans out (the pan offset), and fingerprint each shown frame.
// Every change of the pan offset is one real flip on the panel. For each flip it prints:
//   <ms since previous flip> <yoffset> <content hash> <flag> <changed-while-shown>
// flag: "new" = content never seen before, "SAME" = identical to the previous shown frame,
//       "OLD-n" = identical to the frame shown n flips earlier (a frame going backwards).
// changed-while-shown: "TEAR" if the buffer on screen was written to before the next flip (re-hashed
//       every ms while it is shown), else "ok". Reported for the previous flip, on the line of the next.
// Usage: panmon <seconds>
#include <fcntl.h>
#include <linux/fb.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

static double now_ms(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

// FNV-1a over a sparse grid of the visible buffer (every 8th row, every 4th pixel), skipping the
// top 48 rows where an FPS overlay would make every frame unique.
static uint64_t hash_frame(const uint32_t *buf, int w, int h, int stride_px) {
	uint64_t x = 1469598103934665603ull;
	for (int y = 48; y < h; y += 8) {
		const uint32_t *row = buf + (size_t)y * stride_px;
		for (int i = 0; i < w; i += 4) {
			x ^= row[i] & 0x00FFFFFF;
			x *= 1099511628211ull;
		}
	}
	return x;
}

int main(int argc, char **argv) {
	int secs = argc > 1 ? atoi(argv[1]) : 10;
	int fd = open("/dev/fb0", O_RDONLY);
	if (fd < 0) { perror("fb0"); return 1; }
	struct fb_var_screeninfo v;
	struct fb_fix_screeninfo f;
	ioctl(fd, FBIOGET_VSCREENINFO, &v);
	ioctl(fd, FBIOGET_FSCREENINFO, &f);
	size_t len = (size_t)f.line_length * v.yres_virtual;
	if (len > f.smem_len) len = f.smem_len;
	const uint8_t *mem = mmap(NULL, len, PROT_READ, MAP_SHARED, fd, 0);
	if (mem == MAP_FAILED) { perror("mmap"); return 1; }
	const int stride_px = f.line_length / 4;

	enum { HIST = 8 };
	uint64_t hist[HIST] = {0};
	int nhist = 0;
	unsigned last = ~0u;
	uint64_t shownHash = 0;
	int tornWhileShown = 0;
	double tornAt = 0.0;  // ms after the flip when the shown buffer first changed
	double t0 = now_ms(), lastT = t0;
	while (now_ms() - t0 < secs * 1000.0) {
		ioctl(fd, FBIOGET_VSCREENINFO, &v);
		if (v.yoffset == last && last != ~0u) {
			// Still the same buffer on screen: has anything drawn into it?
			const uint32_t *cur = (const uint32_t *)(mem + (size_t)last * f.line_length);
			if (!tornWhileShown && hash_frame(cur, v.xres, v.yres, stride_px) != shownHash) {
				tornWhileShown = 1;
				tornAt = now_ms() - lastT;
			}
		}
		if (v.yoffset != last) {
			double t = now_ms();
			// The new buffer is on screen from the next vblank; it was finished before the flip was queued.
			const uint32_t *buf = (const uint32_t *)(mem + (size_t)v.yoffset * f.line_length);
			uint64_t hsh = hash_frame(buf, v.xres, v.yres, stride_px);
			char flag[16] = "new";
			for (int k = 0; k < nhist; k++) {
				if (hist[k] == hsh) {
					if (k == 0) snprintf(flag, sizeof(flag), "SAME");
					else snprintf(flag, sizeof(flag), "OLD-%d", k + 1);
					break;
				}
			}
			printf("%.2f %u %016llx %s %s %.1f\n", t - lastT, v.yoffset, (unsigned long long)hsh, flag, tornWhileShown ? "TEAR" : "ok", tornWhileShown ? tornAt : -1.0);
			shownHash = hsh;
			tornWhileShown = 0;
			for (int k = HIST - 1; k > 0; k--) hist[k] = hist[k - 1];
			hist[0] = hsh;
			if (nhist < HIST) nhist++;
			lastT = t;
			last = v.yoffset;
		}
		usleep(1000);
	}
	return 0;
}
