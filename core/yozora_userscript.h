#ifndef YOZORA_USERSCRIPT_H
#define YOZORA_USERSCRIPT_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* user scripts in the format of Tampermonkey and Greasemonkey: a .user.js file with a metadata block
   // ==UserScript== ... // ==/UserScript== of lines "// @key value" */

/* the longest source the core takes, and how far into the file the metadata block may start */
#define YOZORA_USERSCRIPT_SOURCE_MAX (1024 * 1024)
#define YOZORA_USERSCRIPT_HEADER_WINDOW (64 * 1024)
#define YOZORA_USERSCRIPT_PATTERN_MAX 512
#define YOZORA_USERSCRIPT_PATTERNS 32
#define YOZORA_USERSCRIPT_GRANTS 24
#define YOZORA_USERSCRIPT_GRANT_MAX 48
#define YOZORA_USERSCRIPT_URL_MAX 4096
#define YOZORA_USERSCRIPTS_MAX 64
#define YOZORA_USERSCRIPT_ID_LENGTH 16
#define YOZORA_USERSCRIPT_KEY_MAX 512
#define YOZORA_USERSCRIPT_VALUE_MAX (256 * 1024)
#define YOZORA_USERSCRIPT_VALUES_MAX 1000

typedef enum {
    YOZORA_USERSCRIPT_OK,
    /* no "// ==UserScript==" line near the top of the file */
    YOZORA_USERSCRIPT_NO_BLOCK,
    /* the block has no @name, or it is empty */
    YOZORA_USERSCRIPT_NO_NAME,
    /* a value or the source does not fit its limit, nothing is cut */
    YOZORA_USERSCRIPT_TOO_LARGE,
    /* more rules or grants than the limit */
    YOZORA_USERSCRIPT_TOO_MANY,
    /* a null pointer, a buffer without room, a directory or an id that is not usable */
    YOZORA_USERSCRIPT_BAD_ARGUMENT,
    /* the file system refused: the status of the system call is in errno */
    YOZORA_USERSCRIPT_SYSTEM,
    /* no script with this id, or no value with this key */
    YOZORA_USERSCRIPT_MISSING,
    /* the library already holds the most scripts it takes */
    YOZORA_USERSCRIPT_FULL
} yozora_userscript_status;

typedef enum {
    /* after the document is parsed, Tampermonkey's default */
    YOZORA_USERSCRIPT_RUN_IDLE,
    /* before any script of the page */
    YOZORA_USERSCRIPT_RUN_START,
    /* when the document is parsed (document-end and document-body) */
    YOZORA_USERSCRIPT_RUN_END
} yozora_userscript_run_at;

typedef struct {
    char name[128];
    char name_space[256];
    char version[48];
    char description[256];
    int run_at;
    /* "@grant none" or no @grant at all: the script runs in the page and sees its variables, with no GM API */
    int grant_none;
    int noframes;
    int grant_count;
    char grants[YOZORA_USERSCRIPT_GRANTS][YOZORA_USERSCRIPT_GRANT_MAX];
    /* grants this port has no function for, @require and @resource lines, and @include rules written as /regular expressions/. a script with
       any of them still runs, the part that needs them does not work */
    int unsupported_grants;
    int require_count;
    int resource_count;
    int regex_rules;
    int match_count;
    char matches[YOZORA_USERSCRIPT_PATTERNS][YOZORA_USERSCRIPT_PATTERN_MAX];
    int include_count;
    char includes[YOZORA_USERSCRIPT_PATTERNS][YOZORA_USERSCRIPT_PATTERN_MAX];
    int exclude_count;
    char excludes[YOZORA_USERSCRIPT_PATTERNS][YOZORA_USERSCRIPT_PATTERN_MAX];
    int exclude_match_count;
    char exclude_matches[YOZORA_USERSCRIPT_PATTERNS][YOZORA_USERSCRIPT_PATTERN_MAX];
} yozora_userscript;

/* reads the metadata block of a source. out is cleared first and holds what was read before an error */
yozora_userscript_status yozora_userscript_parse(const char *source, size_t length, yozora_userscript *out);

/* 1 for a grant this port provides: GM_addStyle, GM_getValue, GM_setValue, GM_deleteValue, GM_listValues, GM_log, GM_info, GM_xmlhttpRequest,
   unsafeWindow, the GM.* promise forms of them, and none */
int yozora_userscript_grant_supported(const char *grant);

/* 1 when the script runs on the address: some @match or @include rule fits it and no @exclude or @exclude-match does. only http and https
   addresses are matched, the fragment is not part of the address */
int yozora_userscript_matches(const yozora_userscript *script, const char *url);

/* the library: a directory of <id>.user.js files, the id is 16 hex digits of the name and namespace. <id>.off is next to a script that is turned
   off. the values of GM_setValue are in <id>.values/ */
typedef struct {
    char id[YOZORA_USERSCRIPT_ID_LENGTH + 1];
    char name[128];
    char version[48];
    char description[256];
    int enabled;
    int run_at;
    int grant_none;
    /* rules to match an address: @match and @include lines */
    int rule_count;
    int unsupported;
} yozora_userscript_item;

/* the id a script gets: the same name and namespace give the same id, so installing again replaces it */
void yozora_userscript_id(const yozora_userscript *script, char *id, size_t capacity);

/* checks the source and writes it into dir as <id>.user.js (a script with that id is replaced, its off mark and its values are kept). id gets
   the id of the script. dir is made when it does not exist */
yozora_userscript_status yozora_userscripts_install(const char *dir, const char *source, size_t length, char *id, size_t capacity);

/* fills items with the scripts of the library, at most max of them, newest name last is not promised. returns the number or -1 when the
   directory cannot be read (a directory that does not exist holds none) */
int yozora_userscripts_list(const char *dir, yozora_userscript_item *items, int max);

yozora_userscript_status yozora_userscripts_set_enabled(const char *dir, const char *id, int enabled);

/* removes the script, its off mark and its values */
yozora_userscript_status yozora_userscripts_remove(const char *dir, const char *id);

/* the source of a script as a malloc'd text of length bytes (free it), NULL when there is none */
char *yozora_userscripts_read(const char *dir, const char *id, size_t *length);

/* the values of one script. a value is the JSON text the page side made of it. get copies into out (capacity bytes, end mark included) and
   gives the length, TOO_LARGE when it does not fit */
yozora_userscript_status yozora_userscripts_value_get(const char *dir, const char *id, const char *key, char *out, size_t capacity, size_t *length);
yozora_userscript_status yozora_userscripts_value_set(const char *dir, const char *id, const char *key, const char *value, size_t length);
yozora_userscript_status yozora_userscripts_value_delete(const char *dir, const char *id, const char *key);
/* the keys, each ended by a new line, in out. returns the number of keys, -1 on failure, and the status of a text that did not fit is TOO_LARGE
   in *status */
int yozora_userscripts_value_keys(const char *dir, const char *id, char *out, size_t capacity, yozora_userscript_status *status);

#ifdef __cplusplus
}
#endif

#endif
