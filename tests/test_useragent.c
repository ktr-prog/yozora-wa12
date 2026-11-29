#include "yozora_useragent.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

typedef struct {
    const char *input;
    yozora_user_agent_status status;
    const char *output;
} normalize_case;

static const normalize_case normalize_cases[] = {
    {"Mozilla/5.0 test", YOZORA_USER_AGENT_OK, "Mozilla/5.0 test"},
    {"  Mozilla/5.0 test \t\n", YOZORA_USER_AGENT_OK, "Mozilla/5.0 test"},
    {"a", YOZORA_USER_AGENT_OK, "a"},
    {"", YOZORA_USER_AGENT_EMPTY, ""},
    {" \t\r\n ", YOZORA_USER_AGENT_EMPTY, ""},
    {"line\r\nInjected: 1", YOZORA_USER_AGENT_BAD_CHARACTER, ""},
    {"line\nbreak", YOZORA_USER_AGENT_BAD_CHARACTER, ""},
    {"tab\tinside", YOZORA_USER_AGENT_BAD_CHARACTER, ""},
    {"nul-less \x7f", YOZORA_USER_AGENT_BAD_CHARACTER, ""},
    {"\xd0\xbf\xd1\x80\xd0\xb8", YOZORA_USER_AGENT_BAD_CHARACTER, ""},
};

typedef struct {
    const char *text;
    const char *platform;
} platform_case;

static const platform_case platform_cases[] = {
    {"Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/130.0.0.0", "Win32"},
    {"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Safari/605.1.15", "MacIntel"},
    {"Mozilla/5.0 (Linux; Android 10; K) Chrome/130.0.0.0 Mobile Safari/537.36", "Linux armv81"},
    {"Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X) Safari/604.1", "iPad"},
    {"Mozilla/5.0 (X11; Linux x86_64) Firefox/132.0", "Linux x86_64"},
    {"Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) Safari/604.1", NULL},
    {"curl/8.0", NULL},
    {"", NULL},
};

static void check_normalize(void)
{
    char out[YOZORA_USER_AGENT_MAX + 1];
    for (size_t i = 0; i < sizeof normalize_cases / sizeof normalize_cases[0]; i++) {
        memset(out, 'x', sizeof out);
        yozora_user_agent_status status = yozora_user_agent_normalize(normalize_cases[i].input, out, sizeof out);
        if (status != normalize_cases[i].status || strcmp(out, normalize_cases[i].output)) {
            fprintf(stderr, "normalize case %zu: status %d out \"%s\"\n", i, (int)status, out);
            assert(0);
        }
    }
}

static void check_limits(void)
{
    char text[YOZORA_USER_AGENT_MAX + 8];
    char out[YOZORA_USER_AGENT_MAX + 1];
    memset(text, 'a', sizeof text);
    text[YOZORA_USER_AGENT_MAX] = '\0';
    assert(yozora_user_agent_normalize(text, out, sizeof out) == YOZORA_USER_AGENT_OK);
    assert(strlen(out) == YOZORA_USER_AGENT_MAX);
    text[YOZORA_USER_AGENT_MAX] = 'a';
    text[YOZORA_USER_AGENT_MAX + 1] = '\0';
    assert(yozora_user_agent_normalize(text, out, sizeof out) == YOZORA_USER_AGENT_TOO_LONG);
    assert(out[0] == '\0');
    /* white space does not count against the limit */
    memset(text, 'a', sizeof text);
    text[0] = ' ';
    text[YOZORA_USER_AGENT_MAX + 1] = '\0';
    assert(yozora_user_agent_normalize(text, out, sizeof out) == YOZORA_USER_AGENT_OK);
    /* a buffer one byte short of text and end mark is refused, not cut */
    char small[5];
    assert(yozora_user_agent_normalize("abcde", small, sizeof small) == YOZORA_USER_AGENT_TOO_LONG);
    assert(small[0] == '\0');
    assert(yozora_user_agent_normalize("abcd", small, sizeof small) == YOZORA_USER_AGENT_OK);
    assert(!strcmp(small, "abcd"));
    assert(yozora_user_agent_normalize(NULL, out, sizeof out) == YOZORA_USER_AGENT_BAD_ARGUMENT);
    assert(yozora_user_agent_normalize("a", NULL, 8) == YOZORA_USER_AGENT_BAD_ARGUMENT);
    assert(yozora_user_agent_normalize("a", out, 0) == YOZORA_USER_AGENT_BAD_ARGUMENT);
}

static void check_presets(void)
{
    char out[YOZORA_USER_AGENT_MAX + 1];
    assert(yozora_user_agent_preset_text(YOZORA_USER_AGENT_PRESET_DEFAULT) == NULL);
    assert(yozora_user_agent_preset_text(-1) == NULL);
    assert(yozora_user_agent_preset_text(YOZORA_USER_AGENT_PRESET_COUNT) == NULL);
    assert(yozora_user_agent_preset_of(NULL) == YOZORA_USER_AGENT_PRESET_DEFAULT);
    assert(yozora_user_agent_preset_of("") == YOZORA_USER_AGENT_PRESET_DEFAULT);
    assert(yozora_user_agent_preset_of("Mozilla/5.0 typed by hand") == -1);
    for (int preset = 1; preset < YOZORA_USER_AGENT_PRESET_COUNT; preset++) {
        const char *text = yozora_user_agent_preset_text(preset);
        assert(text);
        /* every preset passes its own check unchanged and is found again by its text */
        assert(yozora_user_agent_normalize(text, out, sizeof out) == YOZORA_USER_AGENT_OK);
        assert(!strcmp(out, text));
        assert(yozora_user_agent_preset_of(text) == preset);
        assert(strlen(text) <= YOZORA_USER_AGENT_MAX);
    }
}

static void check_platform(void)
{
    for (size_t i = 0; i < sizeof platform_cases / sizeof platform_cases[0]; i++) {
        const char *platform = yozora_user_agent_platform(platform_cases[i].text);
        if (platform_cases[i].platform ? !platform || strcmp(platform, platform_cases[i].platform) : platform != NULL) {
            fprintf(stderr, "platform case %zu: \"%s\"\n", i, platform ? platform : "(null)");
            assert(0);
        }
    }
    assert(yozora_user_agent_platform(NULL) == NULL);
    /* the presets read as the device they name */
    assert(!strcmp(yozora_user_agent_platform(yozora_user_agent_preset_text(YOZORA_USER_AGENT_PRESET_SAFARI_IPAD)), "iPad"));
    assert(!strcmp(yozora_user_agent_platform(yozora_user_agent_preset_text(YOZORA_USER_AGENT_PRESET_SAFARI_MAC)), "MacIntel"));
    assert(!strcmp(yozora_user_agent_platform(yozora_user_agent_preset_text(YOZORA_USER_AGENT_PRESET_CHROME_WINDOWS)), "Win32"));
    assert(!strcmp(yozora_user_agent_platform(yozora_user_agent_preset_text(YOZORA_USER_AGENT_PRESET_CHROME_ANDROID)), "Linux armv81"));
    assert(!strcmp(yozora_user_agent_platform(yozora_user_agent_preset_text(YOZORA_USER_AGENT_PRESET_FIREFOX_WINDOWS)), "Win32"));
}

int main(void)
{
    check_normalize();
    check_limits();
    check_presets();
    check_platform();
    puts("useragent ok");
    return 0;
}
