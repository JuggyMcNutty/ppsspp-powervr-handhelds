// vkprobe: inspect the TrimUI / PowerVR Vulkan stack and draw a clear color via VK_KHR_display.
// Usage: vkprobe [libpath] [seconds]
//   libpath: libvulkan.so.1 (IMG trampoline, default) or libVK_IMG.so.1 (ICD, uses vk_icdGetInstanceProcAddr)
#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <time.h>
#include <fcntl.h>
#include <linux/fb.h>
#include <sys/ioctl.h>
static int fbfd = -1;
// Which fb0 buffer the panel is scanning out (the PowerVR WSI flips fb0 by panning it).
static unsigned pan(void) {
	struct fb_var_screeninfo v;
	if (fbfd < 0) fbfd = open("/dev/fb0", O_RDONLY);
	if (fbfd < 0 || ioctl(fbfd, FBIOGET_VSCREENINFO, &v) != 0) return ~0u;
	return v.yoffset;
}
static double now_ms(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec*1e3+t.tv_nsec/1e6;}

static PFN_vkGetInstanceProcAddr gipa;
#define G(name) PFN_##name name = (PFN_##name)gipa(inst, #name)

static void ver(const char *what, uint32_t v) {
	printf("%s: %u.%u.%u\n", what, VK_VERSION_MAJOR(v), VK_VERSION_MINOR(v), VK_VERSION_PATCH(v));
}

int main(int argc, char **argv) {
	const char *libname = argc > 1 ? argv[1] : "libvulkan.so.1";
	int seconds = argc > 2 ? atoi(argv[2]) : 2;
	void *lib = dlopen(libname, RTLD_NOW | RTLD_LOCAL);
	if (!lib) { printf("dlopen %s: %s\n", libname, dlerror()); return 1; }
	gipa = (PFN_vkGetInstanceProcAddr)dlsym(lib, "vk_icdGetInstanceProcAddr");
	if (gipa) printf("using vk_icdGetInstanceProcAddr from %s\n", libname);
	else gipa = (PFN_vkGetInstanceProcAddr)dlsym(lib, "vkGetInstanceProcAddr");
	if (!gipa) { printf("no GIPA\n"); return 1; }
	printf("dlsym vkEnumerateInstanceVersion: %p\n", dlsym(lib, "vkEnumerateInstanceVersion"));
	printf("dlsym vkGetPhysicalDeviceProperties2: %p\n", dlsym(lib, "vkGetPhysicalDeviceProperties2"));

	VkInstance inst = VK_NULL_HANDLE;
	G(vkEnumerateInstanceVersion);
	printf("GIPA(NULL, vkEnumerateInstanceVersion): %p\n", (void *)vkEnumerateInstanceVersion);
	uint32_t apiv = VK_API_VERSION_1_0;
	if (vkEnumerateInstanceVersion) { vkEnumerateInstanceVersion(&apiv); ver("instance version", apiv); }
	G(vkEnumerateInstanceExtensionProperties);
	G(vkCreateInstance);
	uint32_t n = 0;
	vkEnumerateInstanceExtensionProperties(NULL, &n, NULL);
	VkExtensionProperties *ie = calloc(n, sizeof(*ie));
	vkEnumerateInstanceExtensionProperties(NULL, &n, ie);
	printf("instance extensions (%u):", n);
	for (uint32_t i = 0; i < n; i++) printf(" %s", ie[i].extensionName);
	printf("\n");

	const char *iext[] = { "VK_KHR_surface", "VK_KHR_display", "VK_KHR_get_physical_device_properties2" };
	VkApplicationInfo ai = { VK_STRUCTURE_TYPE_APPLICATION_INFO };
	ai.apiVersion = apiv;
	VkInstanceCreateInfo ici = { VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO };
	ici.pApplicationInfo = &ai;
	ici.enabledExtensionCount = 3;
	ici.ppEnabledExtensionNames = iext;
	VkResult r = vkCreateInstance(&ici, NULL, &inst);
	printf("vkCreateInstance: %d\n", r);
	if (r) return 1;

	G(vkEnumeratePhysicalDevices); G(vkGetPhysicalDeviceProperties); G(vkGetPhysicalDeviceProperties2);
	G(vkGetPhysicalDeviceProperties2KHR); G(vkEnumerateDeviceExtensionProperties);
	G(vkGetPhysicalDeviceDisplayPropertiesKHR); G(vkGetPhysicalDeviceDisplayPlanePropertiesKHR);
	G(vkGetDisplayModePropertiesKHR); G(vkGetDisplayPlaneSupportedDisplaysKHR);
	G(vkGetDisplayPlaneCapabilitiesKHR); G(vkCreateDisplayPlaneSurfaceKHR);
	G(vkGetPhysicalDeviceSurfaceCapabilitiesKHR); G(vkGetPhysicalDeviceSurfaceFormatsKHR);
	G(vkGetPhysicalDeviceSurfacePresentModesKHR); G(vkGetPhysicalDeviceQueueFamilyProperties);
	G(vkCreateDevice); G(vkGetDeviceProcAddr);
	printf("GIPA vkGetPhysicalDeviceProperties2=%p KHR=%p\n", (void *)vkGetPhysicalDeviceProperties2, (void *)vkGetPhysicalDeviceProperties2KHR);

	uint32_t ngpu = 1;
	VkPhysicalDevice gpu;
	vkEnumeratePhysicalDevices(inst, &ngpu, &gpu);
	VkPhysicalDeviceProperties pp;
	vkGetPhysicalDeviceProperties(gpu, &pp);
	printf("GPU: %s vendor=%04x device=%08x driver=%08x\n", pp.deviceName, pp.vendorID, pp.deviceID, pp.driverVersion);
	ver("device apiVersion", pp.apiVersion);
	vkEnumerateDeviceExtensionProperties(gpu, NULL, &n, NULL);
	VkExtensionProperties *de = calloc(n, sizeof(*de));
	vkEnumerateDeviceExtensionProperties(gpu, NULL, &n, de);
	printf("device extensions (%u):", n);
	for (uint32_t i = 0; i < n; i++) printf(" %s", de[i].extensionName);
	printf("\n");

	uint32_t nd = 0;
	vkGetPhysicalDeviceDisplayPropertiesKHR(gpu, &nd, NULL);
	VkDisplayPropertiesKHR *dp = calloc(nd ? nd : 1, sizeof(*dp));
	vkGetPhysicalDeviceDisplayPropertiesKHR(gpu, &nd, dp);
	printf("displays: %u\n", nd);
	if (!nd) return 1;
	for (uint32_t i = 0; i < nd; i++)
		printf(" display %u '%s' res %ux%u transforms=%x\n", i, dp[i].displayName ? dp[i].displayName : "", dp[i].physicalResolution.width, dp[i].physicalResolution.height, dp[i].supportedTransforms);
	uint32_t np = 0;
	vkGetPhysicalDeviceDisplayPlanePropertiesKHR(gpu, &np, NULL);
	VkDisplayPlanePropertiesKHR *plp = calloc(np ? np : 1, sizeof(*plp));
	vkGetPhysicalDeviceDisplayPlanePropertiesKHR(gpu, &np, plp);
	printf("planes: %u\n", np);
	VkDisplayKHR disp = dp[0].display;
	uint32_t nm = 0;
	vkGetDisplayModePropertiesKHR(gpu, disp, &nm, NULL);
	VkDisplayModePropertiesKHR *mp = calloc(nm ? nm : 1, sizeof(*mp));
	vkGetDisplayModePropertiesKHR(gpu, disp, &nm, mp);
	for (uint32_t i = 0; i < nm; i++)
		printf(" mode %u: %ux%u @%u\n", i, mp[i].parameters.visibleRegion.width, mp[i].parameters.visibleRegion.height, mp[i].parameters.refreshRate);
	uint32_t plane = UINT32_MAX;
	for (uint32_t p = 0; p < np; p++) {
		uint32_t c = 0;
		vkGetDisplayPlaneSupportedDisplaysKHR(gpu, p, &c, NULL);
		VkDisplayKHR *ds = calloc(c ? c : 1, sizeof(*ds));
		vkGetDisplayPlaneSupportedDisplaysKHR(gpu, p, &c, ds);
		VkDisplayPlaneCapabilitiesKHR caps;
		vkGetDisplayPlaneCapabilitiesKHR(gpu, mp[0].displayMode, p, &caps);
		printf(" plane %u: currentStack=%u displays=%u alpha=%x\n", p, plp[p].currentStackIndex, c, caps.supportedAlpha);
		for (uint32_t k = 0; k < c; k++) if (ds[k] == disp && plane == UINT32_MAX) plane = p;
	}
	if (plane == UINT32_MAX) plane = 0;

	VkDisplaySurfaceCreateInfoKHR sci = { VK_STRUCTURE_TYPE_DISPLAY_SURFACE_CREATE_INFO_KHR };
	sci.displayMode = mp[0].displayMode;
	sci.planeIndex = plane;
	sci.transform = VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR;
	sci.alphaMode = VK_DISPLAY_PLANE_ALPHA_OPAQUE_BIT_KHR;
	sci.imageExtent = mp[0].parameters.visibleRegion;
	VkSurfaceKHR surf;
	r = vkCreateDisplayPlaneSurfaceKHR(inst, &sci, NULL, &surf);
	printf("vkCreateDisplayPlaneSurfaceKHR(plane %u): %d\n", plane, r);
	if (r) return 1;
	VkSurfaceCapabilitiesKHR sc;
	vkGetPhysicalDeviceSurfaceCapabilitiesKHR(gpu, surf, &sc);
	printf("surface: min %u max %u images, extent %ux%u, transforms sup=%x cur=%x alpha=%x\n", sc.minImageCount, sc.maxImageCount,
		sc.currentExtent.width, sc.currentExtent.height, sc.supportedTransforms, sc.currentTransform, sc.supportedCompositeAlpha);
	vkGetPhysicalDeviceSurfaceFormatsKHR(gpu, surf, &n, NULL);
	VkSurfaceFormatKHR *sf = calloc(n, sizeof(*sf));
	vkGetPhysicalDeviceSurfaceFormatsKHR(gpu, surf, &n, sf);
	printf("formats:"); for (uint32_t i = 0; i < n; i++) printf(" %d/%d", sf[i].format, sf[i].colorSpace); printf("\n");
	vkGetPhysicalDeviceSurfacePresentModesKHR(gpu, surf, &n, NULL);
	VkPresentModeKHR *pm = calloc(n, sizeof(*pm));
	vkGetPhysicalDeviceSurfacePresentModesKHR(gpu, surf, &n, pm);
	printf("present modes:"); for (uint32_t i = 0; i < n; i++) printf(" %d", pm[i]); printf("\n");

	float prio = 1.0f;
	VkDeviceQueueCreateInfo qci = { VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO };
	qci.queueCount = 1; qci.pQueuePriorities = &prio;
	const char *dext[] = { "VK_KHR_swapchain" };
	VkDeviceCreateInfo dci = { VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO };
	dci.queueCreateInfoCount = 1; dci.pQueueCreateInfos = &qci;
	dci.enabledExtensionCount = 1; dci.ppEnabledExtensionNames = dext;
	VkDevice dev;
	r = vkCreateDevice(gpu, &dci, NULL, &dev);
	printf("vkCreateDevice: %d\n", r);
	if (r) return 1;
#define D(name) PFN_##name name = (PFN_##name)vkGetDeviceProcAddr(dev, #name)
	D(vkGetDeviceQueue); D(vkCreateSwapchainKHR); D(vkGetSwapchainImagesKHR); D(vkAcquireNextImageKHR);
	D(vkQueuePresentKHR); D(vkCreateCommandPool); D(vkAllocateCommandBuffers); D(vkBeginCommandBuffer);
	D(vkEndCommandBuffer); D(vkCmdPipelineBarrier); D(vkCmdClearColorImage); D(vkQueueSubmit);
	D(vkQueueWaitIdle); D(vkCreateSemaphore); D(vkDeviceWaitIdle);
	D(vkCreateRenderPass2); D(vkCreateRenderPass2KHR); D(vkCmdBeginRenderingKHR);
	printf("GDPA vkCreateRenderPass2=%p KHR=%p vkCmdBeginRenderingKHR=%p\n", (void *)vkCreateRenderPass2, (void *)vkCreateRenderPass2KHR, (void *)vkCmdBeginRenderingKHR);
	VkQueue q;
	vkGetDeviceQueue(dev, 0, 0, &q);
	VkSwapchainCreateInfoKHR swci = { VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR };
	swci.surface = surf;
	swci.minImageCount = sc.minImageCount < 2 ? 2 : sc.minImageCount;
	swci.imageFormat = sf[0].format; swci.imageColorSpace = sf[0].colorSpace;
	swci.imageExtent = sc.currentExtent.width == 0xFFFFFFFF ? sci.imageExtent : sc.currentExtent;
	swci.imageArrayLayers = 1;
	swci.imageUsage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT;
	swci.preTransform = sc.currentTransform;
	swci.compositeAlpha = VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR;
	swci.presentMode = VK_PRESENT_MODE_FIFO_KHR;
	swci.clipped = VK_TRUE;
	VkSwapchainKHR sw;
	r = vkCreateSwapchainKHR(dev, &swci, NULL, &sw);
	printf("vkCreateSwapchainKHR: %d\n", r);
	if (r) return 1;
	uint32_t ni = 0;
	vkGetSwapchainImagesKHR(dev, sw, &ni, NULL);
	VkImage *imgs = calloc(ni, sizeof(*imgs));
	vkGetSwapchainImagesKHR(dev, sw, &ni, imgs);
	VkCommandPoolCreateInfo cpci = { VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO };
	cpci.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
	VkCommandPool pool; vkCreateCommandPool(dev, &cpci, NULL, &pool);
	VkCommandBufferAllocateInfo cbai = { VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO };
	cbai.commandPool = pool; cbai.commandBufferCount = 1;
	VkCommandBuffer cb; vkAllocateCommandBuffers(dev, &cbai, &cb);
	VkSemaphoreCreateInfo semci = { VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO };
	VkSemaphore acq; vkCreateSemaphore(dev, &semci, NULL, &acq);
	int frames = seconds * 60;
	const char *sl = getenv("PROBE_SLEEP_US"); int sleepUs = sl ? atoi(sl) : 0; if (sleepUs) frames = seconds * 1000000 / sleepUs;
	double acqMax = 0, acqSum = 0, presMax = 0, presSum = 0;
	double t0 = now_ms(), tp = t0, mx = 0, mn = 1e9;
	for (int f = 0; f < frames; f++) {
		uint32_t idx;
		double ta = now_ms();
		r = vkAcquireNextImageKHR(dev, sw, UINT64_MAX, acq, VK_NULL_HANDLE, &idx);
		ta = now_ms() - ta; acqSum += ta; if (ta > acqMax) acqMax = ta;
		if (getenv("PROBE_PAN") && f < 12)
			printf("frame %d: acquired image %u (waited %.2f ms), panel shows yoffset %u\n", f, idx, ta, pan());
		if (r) { printf("acquire: %d\n", r); break; }
		VkCommandBufferBeginInfo bi = { VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO };
		vkBeginCommandBuffer(cb, &bi);
		VkImageMemoryBarrier b = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER };
		b.oldLayout = VK_IMAGE_LAYOUT_UNDEFINED; b.newLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
		b.srcQueueFamilyIndex = b.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
		b.image = imgs[idx]; b.subresourceRange.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
		b.subresourceRange.levelCount = 1; b.subresourceRange.layerCount = 1;
		b.dstAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
		vkCmdPipelineBarrier(cb, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 1, &b);
		float t = (float)f / frames;
		VkClearColorValue cc = { { t, 0.2f, 1.0f - t, 1.0f } };
		vkCmdClearColorImage(cb, imgs[idx], VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &cc, 1, &b.subresourceRange);
		b.oldLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL; b.newLayout = VK_IMAGE_LAYOUT_PRESENT_SRC_KHR;
		b.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT; b.dstAccessMask = 0;
		vkCmdPipelineBarrier(cb, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0, 0, NULL, 0, NULL, 1, &b);
		vkEndCommandBuffer(cb);
		VkPipelineStageFlags ws = VK_PIPELINE_STAGE_TRANSFER_BIT;
		VkSubmitInfo si = { VK_STRUCTURE_TYPE_SUBMIT_INFO };
		si.waitSemaphoreCount = 1; si.pWaitSemaphores = &acq; si.pWaitDstStageMask = &ws;
		si.commandBufferCount = 1; si.pCommandBuffers = &cb;
		vkQueueSubmit(q, 1, &si, VK_NULL_HANDLE);
		vkQueueWaitIdle(q);
		VkPresentInfoKHR pi = { VK_STRUCTURE_TYPE_PRESENT_INFO_KHR };
		pi.swapchainCount = 1; pi.pSwapchains = &sw; pi.pImageIndices = &idx;
		double tq = now_ms();
		r = vkQueuePresentKHR(q, &pi);
		tq = now_ms() - tq; presSum += tq; if (tq > presMax) presMax = tq;
		if (sleepUs) usleep(sleepUs);
		if (r) { printf("present: %d\n", r); break; }
		double tn = now_ms(); if (f > 5) { if (tn - tp > mx) mx = tn - tp; if (tn - tp < mn) mn = tn - tp; } tp = tn;
	}
	vkDeviceWaitIdle(dev);
	printf("acquire avg %.2f max %.2f ms, present avg %.2f max %.2f ms\n", acqSum / frames, acqMax, presSum / frames, presMax);
	printf("presented %d frames in %.0f ms: %.2f ms/frame (%.2f Hz), min %.2f max %.2f\n", frames, tp - t0, (tp - t0) / frames, 1000.0 * frames / (tp - t0), mn, mx);
	return 0;
}
