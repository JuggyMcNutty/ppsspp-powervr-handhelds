// sdltest: smoke test for the static SDL3 + pvrfb driver on device.
//   sdltest gl [seconds]     - GLES window, cycles clear color, logs gamepad events
//   sdltest vk               - Vulkan: SDL_Vulkan_CreateSurface through pvrfb
//   sdltest audio            - plays a 1 s 440 Hz tone
#include <stdlib.h>
#include <vulkan/vulkan.h>
#include <SDL3/SDL.h>
#include <SDL3/SDL_vulkan.h>
#include <GLES2/gl2.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

static void log_pads(void) {
	int n = 0;
	SDL_JoystickID *ids = SDL_GetGamepads(&n);
	printf("gamepads: %d\n", n);
	for (int i = 0; i < n; i++) {
		char guid[64];
		SDL_GUIDToString(SDL_GetJoystickGUIDForID(ids[i]), guid, sizeof(guid));
		printf("  %s guid=%s\n", SDL_GetGamepadNameForID(ids[i]), guid);
		SDL_OpenGamepad(ids[i]);
	}
	SDL_free(ids);
}

int main(int argc, char **argv) {
	const char *mode = argc > 1 ? argv[1] : "gl";
	int seconds = argc > 2 ? atoi(argv[2]) : 3;
	if (!SDL_Init(SDL_INIT_VIDEO | SDL_INIT_GAMEPAD | SDL_INIT_AUDIO)) {
		printf("SDL_Init: %s\n", SDL_GetError());
		return 1;
	}
	printf("video driver: %s, audio driver: %s\n", SDL_GetCurrentVideoDriver(), SDL_GetCurrentAudioDriver());
	const SDL_DisplayMode *dm = SDL_GetDesktopDisplayMode(SDL_GetPrimaryDisplay());
	if (dm) printf("desktop: %dx%d\n", dm->w, dm->h);

	if (!strcmp(mode, "audio")) {
		SDL_AudioSpec spec = { SDL_AUDIO_F32, 2, 48000 };
		SDL_AudioStream *s = SDL_OpenAudioDeviceStream(SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK, &spec, NULL, NULL);
		if (!s) { printf("audio: %s\n", SDL_GetError()); return 1; }
		static float buf[48000 * 2];
		for (int i = 0; i < 48000; i++) buf[2 * i] = buf[2 * i + 1] = 0.2f * sinf(i * 2 * 3.14159f * 440 / 48000);
		SDL_PutAudioStreamData(s, buf, sizeof(buf));
		SDL_ResumeAudioStreamDevice(s);
		SDL_Delay(1200);
		printf("audio ok\n");
		SDL_Quit();
		return 0;
	}

	if (!strcmp(mode, "vk")) {
		SDL_Window *w = SDL_CreateWindow("vk", 0, 0, SDL_WINDOW_VULKAN | SDL_WINDOW_FULLSCREEN);
		if (!w) { printf("window: %s\n", SDL_GetError()); return 1; }
		Uint32 n;
		const char *const *ext = SDL_Vulkan_GetInstanceExtensions(&n);
		PFN_vkGetInstanceProcAddr gipa = (PFN_vkGetInstanceProcAddr)SDL_Vulkan_GetVkGetInstanceProcAddr();
		PFN_vkCreateInstance ci = (PFN_vkCreateInstance)gipa(NULL, "vkCreateInstance");
		VkInstanceCreateInfo ici = { VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO };
		ici.enabledExtensionCount = n; ici.ppEnabledExtensionNames = ext;
		VkInstance inst;
		printf("vkCreateInstance: %d\n", ci(&ici, NULL, &inst));
		VkSurfaceKHR surf;
		printf("SDL_Vulkan_CreateSurface: %d %s\n", SDL_Vulkan_CreateSurface(w, inst, NULL, &surf), SDL_GetError());
		int pw, ph;
		SDL_GetWindowSizeInPixels(w, &pw, &ph);
		printf("window px %dx%d\n", pw, ph);
		SDL_Quit();
		return 0;
	}

	SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_ES);
	SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 3);
	SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 0);
	SDL_GL_SetAttribute(SDL_GL_ALPHA_SIZE, 0);
	SDL_Window *w = SDL_CreateWindow("gl", 640, 480, SDL_WINDOW_OPENGL | SDL_WINDOW_FULLSCREEN);
	if (!w) { printf("window: %s\n", SDL_GetError()); return 1; }
	SDL_GLContext ctx = SDL_GL_CreateContext(w);
	if (!ctx) { printf("context: %s\n", SDL_GetError()); return 1; }
	int pw, ph;
	SDL_GetWindowSizeInPixels(w, &pw, &ph);
	printf("GL: %s / %s, window %dx%d\n", glGetString(GL_RENDERER), glGetString(GL_VERSION), pw, ph);
	log_pads();
	Uint64 end = SDL_GetTicks() + seconds * 1000;
	int frames = 0;
	while (SDL_GetTicks() < end) {
		SDL_Event e;
		while (SDL_PollEvent(&e)) {
			if (e.type == SDL_EVENT_GAMEPAD_BUTTON_DOWN) printf("button %s\n", SDL_GetGamepadStringForButton(e.gbutton.button));
			if (e.type == SDL_EVENT_GAMEPAD_ADDED) printf("gamepad added\n");
		}
		float t = (float)(frames % 120) / 120.0f;
		glClearColor(t, 0.5f, 1.0f - t, 1.0f);
		glClear(GL_COLOR_BUFFER_BIT);
		SDL_GL_SwapWindow(w);
		frames++;
	}
	printf("frames: %d (%.1f fps)\n", frames, frames / (float)seconds);
	SDL_Quit();
	return 0;
}
