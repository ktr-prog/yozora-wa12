#define _POSIX_C_SOURCE 200809L
#include "yozora_userscript.h"

#include <dirent.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define PATH_CAPACITY 1280

static int valid_dir(const char *dir)
{
    return dir && dir[0] && strlen(dir) <= 700;
}

/* an id is what yozora_userscript_id writes, which keeps every path built from it inside the directory */
static int valid_id(const char *id)
{
    if (!id || strlen(id) != YOZORA_USERSCRIPT_ID_LENGTH)
        return 0;
    for (int i = 0; i < YOZORA_USERSCRIPT_ID_LENGTH; i++) {
        if (!((id[i] >= '0' && id[i] <= '9') || (id[i] >= 'a' && id[i] <= 'f')))
            return 0;
    }
    return 1;
}

static int build(char *out, size_t capacity, const char *dir, const char *id, const char *suffix)
{
    int written = snprintf(out, capacity, "%s/%s%s", dir, id, suffix);
    return written > 0 && (size_t)written < capacity;
}

static int ensure_dir(const char *dir)
{
    if (mkdir(dir, 0755) == 0 || errno == EEXIST)
        return 0;
    return -1;
}

/* the whole file as malloc'd bytes with an end mark, NULL when it is missing, larger than max, or cannot be read */
static char *read_file(const char *path, size_t max, size_t *length)
{
    FILE *file = fopen(path, "rb");
    if (!file)
        return NULL;
    char *text = NULL;
    size_t size = 0, capacity = 0;
    for (;;) {
        if (size == capacity) {
            size_t grown = capacity ? capacity * 2 : 4096;
            if (grown > max + 1)
                grown = max + 1;
            if (grown == capacity)
                goto fail;
            char *bigger = realloc(text, grown + 1);
            if (!bigger)
                goto fail;
            text = bigger;
            capacity = grown;
        }
        size_t got = fread(text + size, 1, capacity - size, file);
        if (got == 0) {
            if (ferror(file))
                goto fail;
            break;
        }
        size += got;
        if (size > max)
            goto fail;
    }
    fclose(file);
    if (!text) {
        text = malloc(1);
        if (!text)
            return NULL;
    }
    text[size] = '\0';
    if (length)
        *length = size;
    return text;
fail:
    fclose(file);
    free(text);
    return NULL;
}

/* writes next to the target and renames, so a reader sees the old file or the new one and an interrupted write leaves the old one */
static int write_file(const char *path, const char *head, size_t head_length, const char *data, size_t length)
{
    char temp[PATH_CAPACITY];
    if (snprintf(temp, sizeof temp, "%s.tmp", path) >= (int)sizeof temp)
        return -1;
    FILE *file = fopen(temp, "wb");
    if (!file)
        return -1;
    int ok = (head_length == 0 || fwrite(head, 1, head_length, file) == head_length) && (length == 0 || fwrite(data, 1, length, file) == length);
    ok = fflush(file) == 0 && ok;
    ok = fclose(file) == 0 && ok;
    if (!ok || rename(temp, path) != 0) {
        unlink(temp);
        return -1;
    }
    return 0;
}

static int is_script_name(const char *name)
{
    size_t length = strlen(name);
    static const char suffix[] = ".user.js";
    if (length != YOZORA_USERSCRIPT_ID_LENGTH + sizeof suffix - 1 || strcmp(name + YOZORA_USERSCRIPT_ID_LENGTH, suffix) != 0)
        return 0;
    char id[YOZORA_USERSCRIPT_ID_LENGTH + 1];
    memcpy(id, name, YOZORA_USERSCRIPT_ID_LENGTH);
    id[YOZORA_USERSCRIPT_ID_LENGTH] = '\0';
    return valid_id(id);
}

int yozora_userscripts_list(const char *dir, yozora_userscript_item *items, int max)
{
    if (!valid_dir(dir) || !items || max < 0)
        return -1;
    DIR *directory = opendir(dir);
    if (!directory)
        return errno == ENOENT ? 0 : -1;
    yozora_userscript *script = malloc(sizeof *script);
    if (!script) {
        closedir(directory);
        return -1;
    }
    int count = 0;
    struct dirent *entry;
    while (count < max && (entry = readdir(directory)) != NULL) {
        if (!is_script_name(entry->d_name))
            continue;
        char path[PATH_CAPACITY];
        if (snprintf(path, sizeof path, "%s/%s", dir, entry->d_name) >= (int)sizeof path)
            continue;
        size_t length = 0;
        char *source = read_file(path, YOZORA_USERSCRIPT_SOURCE_MAX, &length);
        if (!source)
            continue;
        yozora_userscript_status status = yozora_userscript_parse(source, length, script);
        free(source);
        if (status != YOZORA_USERSCRIPT_OK)
            continue;
        yozora_userscript_item *item = &items[count];
        memset(item, 0, sizeof *item);
        memcpy(item->id, entry->d_name, YOZORA_USERSCRIPT_ID_LENGTH);
        snprintf(item->name, sizeof item->name, "%s", script->name);
        snprintf(item->version, sizeof item->version, "%s", script->version);
        snprintf(item->description, sizeof item->description, "%s", script->description);
        char off[PATH_CAPACITY];
        item->enabled = !(build(off, sizeof off, dir, item->id, ".off") && access(off, F_OK) == 0);
        item->run_at = script->run_at;
        item->grant_none = script->grant_none;
        item->rule_count = script->match_count + script->include_count;
        item->unsupported = script->unsupported_grants + script->require_count + script->resource_count + script->regex_rules;
        count++;
    }
    free(script);
    closedir(directory);
    return count;
}

yozora_userscript_status yozora_userscripts_install(const char *dir, const char *source, size_t length, char *id, size_t capacity)
{
    if (id && capacity)
        id[0] = '\0';
    if (!valid_dir(dir) || !source || !id || capacity < YOZORA_USERSCRIPT_ID_LENGTH + 1)
        return YOZORA_USERSCRIPT_BAD_ARGUMENT;
    yozora_userscript *script = malloc(sizeof *script);
    if (!script)
        return YOZORA_USERSCRIPT_SYSTEM;
    yozora_userscript_status status = yozora_userscript_parse(source, length, script);
    if (status != YOZORA_USERSCRIPT_OK) {
        free(script);
        return status;
    }
    char made[YOZORA_USERSCRIPT_ID_LENGTH + 1];
    yozora_userscript_id(script, made, sizeof made);
    free(script);
    if (ensure_dir(dir) != 0)
        return YOZORA_USERSCRIPT_SYSTEM;
    char path[PATH_CAPACITY];
    if (!build(path, sizeof path, dir, made, ".user.js"))
        return YOZORA_USERSCRIPT_BAD_ARGUMENT;
    /* a script that is new takes a place of the library, one that is replaced does not */
    if (access(path, F_OK) != 0) {
        yozora_userscript_item *items = malloc(sizeof *items * YOZORA_USERSCRIPTS_MAX);
        if (!items)
            return YOZORA_USERSCRIPT_SYSTEM;
        int have = yozora_userscripts_list(dir, items, YOZORA_USERSCRIPTS_MAX);
        free(items);
        if (have < 0)
            return YOZORA_USERSCRIPT_SYSTEM;
        if (have >= YOZORA_USERSCRIPTS_MAX)
            return YOZORA_USERSCRIPT_FULL;
    }
    if (write_file(path, NULL, 0, source, length) != 0)
        return YOZORA_USERSCRIPT_SYSTEM;
    memcpy(id, made, sizeof made);
    return YOZORA_USERSCRIPT_OK;
}

yozora_userscript_status yozora_userscripts_set_enabled(const char *dir, const char *id, int enabled)
{
    if (!valid_dir(dir) || !valid_id(id))
        return YOZORA_USERSCRIPT_BAD_ARGUMENT;
    char path[PATH_CAPACITY], off[PATH_CAPACITY];
    if (!build(path, sizeof path, dir, id, ".user.js") || !build(off, sizeof off, dir, id, ".off"))
        return YOZORA_USERSCRIPT_BAD_ARGUMENT;
    if (access(path, F_OK) != 0)
        return YOZORA_USERSCRIPT_MISSING;
    if (enabled) {
        if (unlink(off) != 0 && errno != ENOENT)
            return YOZORA_USERSCRIPT_SYSTEM;
        return YOZORA_USERSCRIPT_OK;
    }
    FILE *file = fopen(off, "wb");
    if (!file)
        return YOZORA_USERSCRIPT_SYSTEM;
    return fclose(file) == 0 ? YOZORA_USERSCRIPT_OK : YOZORA_USERSCRIPT_SYSTEM;
}

static void remove_values_dir(const char *path)
{
    DIR *directory = opendir(path);
    if (!directory)
        return;
    struct dirent *entry;
    while ((entry = readdir(directory)) != NULL) {
        if (entry->d_name[0] == '.')
            continue;
        char file[PATH_CAPACITY];
        if (snprintf(file, sizeof file, "%s/%s", path, entry->d_name) < (int)sizeof file)
            unlink(file);
    }
    closedir(directory);
    rmdir(path);
}

yozora_userscript_status yozora_userscripts_remove(const char *dir, const char *id)
{
    if (!valid_dir(dir) || !valid_id(id))
        return YOZORA_USERSCRIPT_BAD_ARGUMENT;
    char path[PATH_CAPACITY], off[PATH_CAPACITY], values[PATH_CAPACITY];
    if (!build(path, sizeof path, dir, id, ".user.js") || !build(off, sizeof off, dir, id, ".off") || !build(values, sizeof values, dir, id, ".values"))
        return YOZORA_USERSCRIPT_BAD_ARGUMENT;
    if (unlink(path) != 0)
        return errno == ENOENT ? YOZORA_USERSCRIPT_MISSING : YOZORA_USERSCRIPT_SYSTEM;
    unlink(off);
    remove_values_dir(values);
    return YOZORA_USERSCRIPT_OK;
}

char *yozora_userscripts_read(const char *dir, const char *id, size_t *length)
{
    if (length)
        *length = 0;
    if (!valid_dir(dir) || !valid_id(id))
        return NULL;
    char path[PATH_CAPACITY];
    if (!build(path, sizeof path, dir, id, ".user.js"))
        return NULL;
    return read_file(path, YOZORA_USERSCRIPT_SOURCE_MAX, length);
}

/* a value file is "<key length>\n<key><value>", named by a hash of the key. a second key with the same hash is refused, not mixed in */
static int value_path(char *out, size_t capacity, const char *dir, const char *id, const char *key)
{
    uint64_t hash = 1469598103934665603ULL;
    for (const unsigned char *c = (const unsigned char *)key; *c; c++) {
        hash ^= *c;
        hash *= 1099511628211ULL;
    }
    int written = snprintf(out, capacity, "%s/%s.values/%016llx", dir, id, (unsigned long long)hash);
    return written > 0 && (size_t)written < capacity;
}

/* splits a value file: the key (checked against the one asked for when given) and where the value starts */
static int split_value(const char *text, size_t length, const char **key, size_t *key_length, const char **value)
{
    size_t i = 0, n = 0;
    while (i < length && text[i] >= '0' && text[i] <= '9' && n <= YOZORA_USERSCRIPT_KEY_MAX) {
        n = n * 10 + (size_t)(text[i] - '0');
        i++;
    }
    if (i == 0 || i >= length || text[i] != '\n' || n > YOZORA_USERSCRIPT_KEY_MAX || i + 1 + n > length)
        return 0;
    *key = text + i + 1;
    *key_length = n;
    *value = text + i + 1 + n;
    return 1;
}

yozora_userscript_status yozora_userscripts_value_get(const char *dir, const char *id, const char *key, char *out, size_t capacity, size_t *length)
{
    if (length)
        *length = 0;
    if (out && capacity)
        out[0] = '\0';
    if (!valid_dir(dir) || !valid_id(id) || !key || !out || !capacity)
        return YOZORA_USERSCRIPT_BAD_ARGUMENT;
    char path[PATH_CAPACITY];
    if (strlen(key) > YOZORA_USERSCRIPT_KEY_MAX || !value_path(path, sizeof path, dir, id, key))
        return YOZORA_USERSCRIPT_BAD_ARGUMENT;
    size_t size = 0;
    char *text = read_file(path, YOZORA_USERSCRIPT_VALUE_MAX + YOZORA_USERSCRIPT_KEY_MAX + 32, &size);
    if (!text)
        return errno == ENOENT || errno == 0 ? YOZORA_USERSCRIPT_MISSING : YOZORA_USERSCRIPT_SYSTEM;
    const char *stored, *value;
    size_t stored_length;
    yozora_userscript_status status = YOZORA_USERSCRIPT_MISSING;
    if (split_value(text, size, &stored, &stored_length, &value) && stored_length == strlen(key) && memcmp(stored, key, stored_length) == 0) {
        size_t value_length = size - (size_t)(value - text);
        if (value_length >= capacity) {
            status = YOZORA_USERSCRIPT_TOO_LARGE;
        } else {
            memcpy(out, value, value_length);
            out[value_length] = '\0';
            if (length)
                *length = value_length;
            status = YOZORA_USERSCRIPT_OK;
        }
    }
    free(text);
    return status;
}

static int count_values(const char *folder)
{
    DIR *directory = opendir(folder);
    if (!directory)
        return 0;
    int count = 0;
    struct dirent *entry;
    while ((entry = readdir(directory)) != NULL) {
        if (entry->d_name[0] != '.' && !strstr(entry->d_name, ".tmp"))
            count++;
    }
    closedir(directory);
    return count;
}

yozora_userscript_status yozora_userscripts_value_set(const char *dir, const char *id, const char *key, const char *value, size_t length)
{
    if (!valid_dir(dir) || !valid_id(id) || !key || (!value && length))
        return YOZORA_USERSCRIPT_BAD_ARGUMENT;
    size_t key_length = strlen(key);
    if (key_length == 0 || key_length > YOZORA_USERSCRIPT_KEY_MAX || length > YOZORA_USERSCRIPT_VALUE_MAX)
        return YOZORA_USERSCRIPT_TOO_LARGE;
    char folder[PATH_CAPACITY], path[PATH_CAPACITY];
    if (!build(folder, sizeof folder, dir, id, ".values") || !value_path(path, sizeof path, dir, id, key))
        return YOZORA_USERSCRIPT_BAD_ARGUMENT;
    if (ensure_dir(dir) != 0 || ensure_dir(folder) != 0)
        return YOZORA_USERSCRIPT_SYSTEM;
    size_t size = 0;
    char *existing = read_file(path, YOZORA_USERSCRIPT_VALUE_MAX + YOZORA_USERSCRIPT_KEY_MAX + 32, &size);
    if (existing) {
        const char *stored, *rest;
        size_t stored_length;
        int same = split_value(existing, size, &stored, &stored_length, &rest) && stored_length == key_length && memcmp(stored, key, key_length) == 0;
        free(existing);
        if (!same)
            return YOZORA_USERSCRIPT_BAD_ARGUMENT;
    } else if (count_values(folder) >= YOZORA_USERSCRIPT_VALUES_MAX) {
        return YOZORA_USERSCRIPT_TOO_MANY;
    }
    char head[32];
    int head_length = snprintf(head, sizeof head, "%zu\n", key_length);
    size_t total = (size_t)head_length + key_length + length;
    char *buffer = malloc(total ? total : 1);
    if (!buffer)
        return YOZORA_USERSCRIPT_SYSTEM;
    memcpy(buffer, head, (size_t)head_length);
    memcpy(buffer + head_length, key, key_length);
    if (length)
        memcpy(buffer + head_length + key_length, value, length);
    int result = write_file(path, NULL, 0, buffer, total);
    free(buffer);
    return result == 0 ? YOZORA_USERSCRIPT_OK : YOZORA_USERSCRIPT_SYSTEM;
}

yozora_userscript_status yozora_userscripts_value_delete(const char *dir, const char *id, const char *key)
{
    if (!valid_dir(dir) || !valid_id(id) || !key || strlen(key) > YOZORA_USERSCRIPT_KEY_MAX)
        return YOZORA_USERSCRIPT_BAD_ARGUMENT;
    char path[PATH_CAPACITY];
    if (!value_path(path, sizeof path, dir, id, key))
        return YOZORA_USERSCRIPT_BAD_ARGUMENT;
    size_t size = 0;
    char *text = read_file(path, YOZORA_USERSCRIPT_VALUE_MAX + YOZORA_USERSCRIPT_KEY_MAX + 32, &size);
    if (!text)
        return YOZORA_USERSCRIPT_MISSING;
    const char *stored, *value;
    size_t stored_length;
    int same = split_value(text, size, &stored, &stored_length, &value) && stored_length == strlen(key) && memcmp(stored, key, stored_length) == 0;
    free(text);
    if (!same)
        return YOZORA_USERSCRIPT_MISSING;
    return unlink(path) == 0 ? YOZORA_USERSCRIPT_OK : YOZORA_USERSCRIPT_SYSTEM;
}

int yozora_userscripts_value_keys(const char *dir, const char *id, char *out, size_t capacity, yozora_userscript_status *status)
{
    yozora_userscript_status local;
    if (!status)
        status = &local;
    *status = YOZORA_USERSCRIPT_OK;
    if (out && capacity)
        out[0] = '\0';
    if (!valid_dir(dir) || !valid_id(id) || !out || !capacity) {
        *status = YOZORA_USERSCRIPT_BAD_ARGUMENT;
        return -1;
    }
    char folder[PATH_CAPACITY];
    if (!build(folder, sizeof folder, dir, id, ".values")) {
        *status = YOZORA_USERSCRIPT_BAD_ARGUMENT;
        return -1;
    }
    DIR *directory = opendir(folder);
    if (!directory)
        return errno == ENOENT ? 0 : -1;
    int count = 0;
    size_t used = 0;
    struct dirent *entry;
    while ((entry = readdir(directory)) != NULL) {
        if (entry->d_name[0] == '.' || strstr(entry->d_name, ".tmp"))
            continue;
        char path[PATH_CAPACITY];
        if (snprintf(path, sizeof path, "%s/%s", folder, entry->d_name) >= (int)sizeof path)
            continue;
        size_t size = 0;
        char *text = read_file(path, YOZORA_USERSCRIPT_VALUE_MAX + YOZORA_USERSCRIPT_KEY_MAX + 32, &size);
        if (!text)
            continue;
        const char *key, *value;
        size_t key_length;
        if (split_value(text, size, &key, &key_length, &value)) {
            if (used + key_length + 1 >= capacity) {
                *status = YOZORA_USERSCRIPT_TOO_LARGE;
                free(text);
                closedir(directory);
                return -1;
            }
            memcpy(out + used, key, key_length);
            used += key_length;
            out[used++] = '\n';
            out[used] = '\0';
            count++;
        }
        free(text);
    }
    closedir(directory);
    return count;
}
