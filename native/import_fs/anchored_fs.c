#include "anchored_fs.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#ifndef O_CLOEXEC
#define O_CLOEXEC 0
#endif

struct omao_fs_node {
    int fd;
    char *name;
    dev_t device;
    ino_t inode;
};

struct omao_fs_anchor {
    char *root_path;
    struct omao_fs_node *nodes;
    size_t count;
    int owned_directory;
    int direct_writer_used;
    int native_task_used;
};

struct omao_fs_writer {
    int fd;
    int closed;
    int existing_directory_file;
    omao_fs_anchor *file;
    struct omao_fs_writer *next;
};

struct omao_fs_reader {
    DIR *directory;
    dev_t device;
    ino_t inode;
};

struct omao_fs_task_lease {
    int fd;
    int release_uncertain;
    struct omao_fs_task_lease *next;
};

struct omao_fs_task {
    int64_t token;
    int closing;
    omao_fs_anchor *directory;
    char *output_name;
    int output_taken;
    omao_fs_writer *output_writer;
    omao_fs_anchor *work;
    int work_uncertain;
    struct omao_fs_task_lease *leases;
    struct omao_fs_task *next;
};

static pthread_mutex_t task_mutex = PTHREAD_MUTEX_INITIALIZER;
static struct omao_fs_task *tasks;
static struct omao_fs_writer *writers;

/* This registry survives Dart provider and Flutter engine recreation. It is
 * deliberately never cleared: reopening a root must not scan around old work. */
struct claimed_user_root {
    char *path;
    dev_t device;
    ino_t inode;
    int has_identity;
    struct claimed_user_root *next;
};
static pthread_mutex_t root_claim_mutex = PTHREAD_MUTEX_INITIALIZER;
static struct claimed_user_root *claimed_user_roots;
static int root_claim_unavailable;

int omao_fs_claim_user_root(const char *path) {
    if (path == NULL || path[0] != '/' || pthread_mutex_lock(&root_claim_mutex) != 0)
        return 0;
    int result = 0;
    char *probe = NULL, *resolved = NULL, *canonical = NULL;
    struct claimed_user_root *item = NULL;
    if (root_claim_unavailable) goto done;
    probe = strdup(path);
    if (probe == NULL) goto unavailable;
    for (;;) {
        resolved = realpath(probe, NULL);
        if (resolved != NULL) break;
        if (errno != ENOENT) goto unavailable;
        char *slash = strrchr(probe, '/');
        if (slash == NULL || slash == probe) goto unavailable;
        *slash = '\0';
    }
    size_t prefix = strlen(probe), base = strlen(resolved);
    const char *tail = path + prefix;
    if (base == 1 && resolved[0] == '/' && tail[0] == '/') tail++;
    size_t suffix = strlen(tail);
    canonical = malloc(base + suffix + 1);
    if (canonical == NULL) goto unavailable;
    memcpy(canonical, resolved, base);
    memcpy(canonical + base, tail, suffix + 1);
    struct stat st;
    int has_identity = stat(path, &st) == 0;
    if (has_identity && !S_ISDIR(st.st_mode)) goto unavailable;
    if (!has_identity && errno != ENOENT) goto unavailable;
    for (item = claimed_user_roots; item != NULL; item = item->next) {
        if (strcmp(item->path, canonical) == 0 ||
            (has_identity && item->has_identity && item->device == st.st_dev &&
             item->inode == st.st_ino)) {
            if (has_identity && !item->has_identity) {
                item->device = st.st_dev;
                item->inode = st.st_ino;
                item->has_identity = 1;
            }
            result = 2;
            goto done;
        }
    }
    item = calloc(1, sizeof(*item));
    if (item == NULL) goto unavailable;
    item->path = canonical;
    canonical = NULL;
    item->has_identity = has_identity;
    if (has_identity) { item->device = st.st_dev; item->inode = st.st_ino; }
    item->next = claimed_user_roots;
    claimed_user_roots = item;
    result = 1;
    goto done;
unavailable:
    /* An unidentifiable attempt could alias a later path. Fail closed for the
     * remainder of the process rather than grant that later path a chance. */
    root_claim_unavailable = 1;
done:
    free(probe);
    free(resolved);
    free(canonical);
    pthread_mutex_unlock(&root_claim_mutex);
    return result;
}

static int valid_name(const char *name) {
    return name != NULL && name[0] != '\0' && strcmp(name, ".") != 0 &&
           strcmp(name, "..") != 0 && strchr(name, '/') == NULL;
}

static int same_object(const struct stat *a, const struct omao_fs_node *b) {
    return a->st_dev == b->device && a->st_ino == b->inode;
}

/* Caller holds task_mutex. */
static int task_holds_directory(const omao_fs_anchor *anchor, size_t index) {
    for (const struct omao_fs_task *task = tasks; task != NULL; task = task->next) {
        const omao_fs_anchor *held = task->directory;
        const struct omao_fs_node *a = &anchor->nodes[index];
        if (anchor->nodes[0].device != held->nodes[0].device ||
            anchor->nodes[0].inode != held->nodes[0].inode) continue;
        for (size_t i = 0; i < held->count; i++) {
            const struct omao_fs_node *b = &held->nodes[i];
            if (a->device == b->device && a->inode == b->inode) return 1;
        }
    }
    return 0;
}

/* A task in a sibling subtree does not reserve the whole common parent. */
static int task_owns_directory_or_ancestor(const omao_fs_anchor *directory) {
    for (const struct omao_fs_task *task = tasks; task != NULL; task = task->next) {
        const omao_fs_anchor *held = task->directory;
        if (directory->nodes[0].device != held->nodes[0].device ||
            directory->nodes[0].inode != held->nodes[0].inode) continue;
        const struct omao_fs_node *target = &held->nodes[held->count - 1];
        for (size_t i = 0; i < directory->count; i++) {
            if (directory->nodes[i].device == target->device &&
                directory->nodes[i].inode == target->inode) return 1;
        }
    }
    return 0;
}

/* Caller holds task_mutex. */
static int writer_holds_directory(const omao_fs_anchor *anchor, size_t index) {
    const struct omao_fs_node *wanted = &anchor->nodes[index];
    for (const struct omao_fs_writer *writer = writers; writer != NULL; writer = writer->next) {
        const omao_fs_anchor *held = writer->file;
        if (anchor->nodes[0].device != held->nodes[0].device ||
            anchor->nodes[0].inode != held->nodes[0].inode) continue;
        for (size_t i = 0; i + 1 < held->count; i++) {
            if (wanted->device == held->nodes[i].device &&
                wanted->inode == held->nodes[i].inode) return 1;
        }
    }
    return 0;
}

/* Require the exact name returned by the filesystem. Do not guess case or
 * Unicode equivalence when an alias spelling was supplied. */
static int has_exact_entry(int parent_fd, const char *name) {
    int scan_fd = openat(parent_fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (scan_fd < 0) return 0;
    DIR *dir = fdopendir(scan_fd);
    if (dir == NULL) {
        close(scan_fd);
        return 0;
    }
    int found = 0;
    errno = 0;
    struct dirent *entry;
    while ((entry = readdir(dir)) != NULL) {
        if (strcmp(entry->d_name, name) == 0) {
            found = 1;
            break;
        }
    }
    if (!found && errno != 0) found = 0;
    closedir(dir);
    return found;
}

static int directory_is_empty(int directory_fd) {
    int fd = openat(directory_fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0) return 0;
    DIR *stream = fdopendir(fd);
    if (stream == NULL) { close(fd); return 0; }
    int empty = 1;
    for (;;) {
        errno = 0;
        struct dirent *entry = readdir(stream);
        if (entry == NULL) { if (errno != 0) empty = 0; break; }
        if (strcmp(entry->d_name, ".") != 0 && strcmp(entry->d_name, "..") != 0) {
            empty = 0;
            break;
        }
    }
    closedir(stream);
    return empty;
}

/* A task may leave only its already registered output after it exits. */
static int directory_contains_only(int directory_fd, const char *allowed) {
    int fd = openat(directory_fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0) return 0;
    DIR *stream = fdopendir(fd);
    if (stream == NULL) { close(fd); return 0; }
    int valid = 1;
    for (;;) {
        errno = 0;
        struct dirent *entry = readdir(stream);
        if (entry == NULL) { if (errno != 0) valid = 0; break; }
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0)
            continue;
        if (allowed == NULL || strcmp(entry->d_name, allowed) != 0) {
            valid = 0;
            break;
        }
    }
    closedir(stream);
    return valid;
}

void omao_fs_close(omao_fs_anchor *anchor) {
    if (anchor == NULL) return;
    for (size_t i = 0; i < anchor->count; i++) {
        if (anchor->nodes[i].fd >= 0) close(anchor->nodes[i].fd);
        free(anchor->nodes[i].name);
    }
    free(anchor->nodes);
    free(anchor->root_path);
    free(anchor);
}

omao_fs_anchor *omao_fs_open_root(const char *path) {
    if (path == NULL || path[0] != '/') return NULL;
    int fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISDIR(st.st_mode)) {
        close(fd);
        return NULL;
    }
    omao_fs_anchor *anchor = calloc(1, sizeof(*anchor));
    if (anchor == NULL) {
        close(fd);
        return NULL;
    }
    anchor->root_path = strdup(path);
    anchor->nodes = calloc(1, sizeof(*anchor->nodes));
    if (anchor->root_path == NULL || anchor->nodes == NULL) {
        close(fd);
        omao_fs_close(anchor);
        return NULL;
    }
    anchor->count = 1;
    anchor->nodes[0].fd = fd;
    anchor->nodes[0].device = st.st_dev;
    anchor->nodes[0].inode = st.st_ino;
    return anchor;
}

int omao_fs_revalidate(const omao_fs_anchor *anchor) {
    if (anchor == NULL || anchor->count == 0) return 0;
    int root_fd = open(anchor->root_path,
                       O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (root_fd < 0) return 0;
    struct stat st;
    int valid = fstat(root_fd, &st) == 0 && same_object(&st, &anchor->nodes[0]);
    close(root_fd);
    if (!valid) return 0;
    for (size_t i = 0; i < anchor->count; i++) {
        const struct omao_fs_node *node = &anchor->nodes[i];
        if (fstat(node->fd, &st) != 0 || !same_object(&st, node)) return 0;
        if (i == 0) continue;
        int parent_fd = anchor->nodes[i - 1].fd;
        if (!has_exact_entry(parent_fd, node->name) ||
            fstatat(parent_fd, node->name, &st, AT_SYMLINK_NOFOLLOW) != 0 ||
            S_ISLNK(st.st_mode) || !same_object(&st, node)) return 0;
    }
    return 1;
}

omao_fs_anchor *omao_fs_open_child(const omao_fs_anchor *parent,
                                    const char *name, int directory) {
    if (parent == NULL || !valid_name(name) || !omao_fs_revalidate(parent))
        return NULL;
    const struct omao_fs_node *last = &parent->nodes[parent->count - 1];
    struct stat parent_stat;
    if (fstat(last->fd, &parent_stat) != 0 || !S_ISDIR(parent_stat.st_mode) ||
        !has_exact_entry(last->fd, name)) return NULL;
    int flags = O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK;
    if (directory) flags |= O_DIRECTORY;
    int fd = openat(last->fd, name, flags);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_dev != parent->nodes[0].device ||
        (directory ? !S_ISDIR(st.st_mode) : !S_ISREG(st.st_mode))) {
        close(fd);
        return NULL;
    }
    omao_fs_anchor *child = calloc(1, sizeof(*child));
    if (child == NULL) { close(fd); return NULL; }
    child->root_path = strdup(parent->root_path);
    child->nodes = calloc(parent->count + 1, sizeof(*child->nodes));
    if (child->root_path == NULL || child->nodes == NULL) {
        close(fd);
        omao_fs_close(child);
        return NULL;
    }
    for (size_t i = 0; i < parent->count; i++) {
        child->nodes[i].fd = fcntl(parent->nodes[i].fd, F_DUPFD_CLOEXEC, 0);
        if (child->nodes[i].fd < 0) { close(fd); omao_fs_close(child); return NULL; }
        child->count++;
        child->nodes[i].device = parent->nodes[i].device;
        child->nodes[i].inode = parent->nodes[i].inode;
        if (parent->nodes[i].name != NULL) {
            child->nodes[i].name = strdup(parent->nodes[i].name);
            if (child->nodes[i].name == NULL) { close(fd); omao_fs_close(child); return NULL; }
        }
    }
    struct omao_fs_node *node = &child->nodes[child->count++];
    node->fd = fd;
    node->device = st.st_dev;
    node->inode = st.st_ino;
    node->name = strdup(name);
    if (node->name == NULL || !omao_fs_revalidate(child)) {
        omao_fs_close(child);
        return NULL;
    }
    return child;
}

int64_t omao_fs_device(const omao_fs_anchor *anchor) {
    if (anchor == NULL || anchor->count == 0) return -1;
    return (int64_t)anchor->nodes[anchor->count - 1].device;
}

int64_t omao_fs_inode(const omao_fs_anchor *anchor) {
    if (anchor == NULL || anchor->count == 0) return -1;
    return (int64_t)anchor->nodes[anchor->count - 1].inode;
}

int64_t omao_fs_parent_inode(const omao_fs_anchor *anchor) {
    if (anchor == NULL || anchor->count < 2) return -1;
    return (int64_t)anchor->nodes[anchor->count - 2].inode;
}

omao_fs_anchor *omao_fs_mkdir_owned(const omao_fs_anchor *parent,
                                    const char *name, int *created) {
    if (created == NULL) return NULL;
    *created = 0;
    if (parent == NULL || !valid_name(name) || !omao_fs_revalidate(parent))
        return NULL;
    int parent_fd = parent->nodes[parent->count - 1].fd;
    if (mkdirat(parent_fd, name, 0700) != 0) return NULL;
    *created = 1;
    /* No ownership is granted until the created directory can be anchored.
     * If anchoring fails, preserve it rather than deleting an unknown entry. */
    omao_fs_anchor *result = omao_fs_open_child(parent, name, 1);
    if (result != NULL) result->owned_directory = 1;
    return result;
}

omao_fs_writer *omao_fs_create_owned_file(omao_fs_anchor *directory,
                                          const char *name, int *created_entry) {
    if (created_entry == NULL) return NULL;
    *created_entry = 0;
    if (directory == NULL || !directory->owned_directory || !valid_name(name) ||
        pthread_mutex_lock(&task_mutex) != 0) return NULL;
    if (directory->direct_writer_used || directory->native_task_used ||
        !omao_fs_revalidate(directory) ||
        task_holds_directory(directory, directory->count - 1) ||
        writer_holds_directory(directory, directory->count - 1)) {
        pthread_mutex_unlock(&task_mutex);
        return NULL;
    }
    int directory_fd = directory->nodes[directory->count - 1].fd;
    int fd = openat(directory_fd, name,
                    O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) { pthread_mutex_unlock(&task_mutex); return NULL; }
    *created_entry = 1;
    directory->direct_writer_used = 1;
    struct stat created;
    if (fstat(fd, &created) != 0 || !S_ISREG(created.st_mode)) {
        close(fd);
        pthread_mutex_unlock(&task_mutex);
        return NULL;
    }
    omao_fs_anchor *file = omao_fs_open_child(directory, name, 0);
    if (file == NULL || !same_object(&created, &file->nodes[file->count - 1])) {
        close(fd);
        omao_fs_close(file);
        pthread_mutex_unlock(&task_mutex);
        return NULL;
    }
    omao_fs_writer *writer = calloc(1, sizeof(*writer));
    if (writer == NULL) {
        close(fd);
        omao_fs_close(file);
        pthread_mutex_unlock(&task_mutex);
        return NULL;
    }
    writer->fd = fd;
    writer->file = file;
    writer->next = writers;
    writers = writer;
    pthread_mutex_unlock(&task_mutex);
    return writer;
}

omao_fs_writer *omao_fs_create_exclusive_file_in_existing_directory(
    omao_fs_anchor *directory, const char *name, int *status, int *error_code) {
    if (status == NULL || error_code == NULL) return NULL;
    *status = 3;
    *error_code = EINVAL;
    if (directory == NULL || directory->count == 0 || !valid_name(name)) return NULL;
    int lock_error = pthread_mutex_lock(&task_mutex);
    if (lock_error != 0) { *error_code = lock_error; return NULL; }
    if (!omao_fs_revalidate(directory) ||
        task_owns_directory_or_ancestor(directory)) {
        *error_code = EIO;
        pthread_mutex_unlock(&task_mutex);
        return NULL;
    }
    int directory_fd = directory->nodes[directory->count - 1].fd;
    int fd = openat(directory_fd, name,
                    O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) {
        *error_code = errno;
        *status = errno == EEXIST ? 2 : 3;
        pthread_mutex_unlock(&task_mutex);
        return NULL;
    }
    *status = 4;
    *error_code = EIO;
    struct stat created;
    if (fstat(fd, &created) != 0) {
        *error_code = errno;
        close(fd);
        pthread_mutex_unlock(&task_mutex);
        return NULL;
    }
    if (!S_ISREG(created.st_mode)) {
        close(fd);
        pthread_mutex_unlock(&task_mutex);
        return NULL;
    }
    omao_fs_anchor *file = omao_fs_open_child(directory, name, 0);
    if (file == NULL || !same_object(&created, &file->nodes[file->count - 1])) {
        close(fd);
        omao_fs_close(file);
        pthread_mutex_unlock(&task_mutex);
        return NULL;
    }
    omao_fs_writer *writer = calloc(1, sizeof(*writer));
    if (writer == NULL) {
        *error_code = ENOMEM;
        close(fd);
        omao_fs_close(file);
        pthread_mutex_unlock(&task_mutex);
        return NULL;
    }
    writer->fd = fd;
    writer->file = file;
    writer->existing_directory_file = 1;
    writer->next = writers;
    writers = writer;
    *status = 1;
    *error_code = 0;
    pthread_mutex_unlock(&task_mutex);
    return writer;
}

int omao_fs_writer_write_with_error(omao_fs_writer *writer, const uint8_t *bytes,
                                   uint32_t length, int *error_code) {
    if (error_code == NULL) return 0;
    *error_code = EINVAL;
    if (writer == NULL || writer->closed || (length != 0 && bytes == NULL) ||
        writer->file == NULL) return 0;
    if (!omao_fs_revalidate(writer->file)) { *error_code = EIO; return 0; }
    uint32_t offset = 0;
    while (offset < length) {
        ssize_t written = write(writer->fd, bytes + offset, length - offset);
        if (written < 0 && errno == EINTR) continue;
        if (written <= 0) { *error_code = written < 0 ? errno : EIO; return 0; }
        offset += (uint32_t)written;
    }
    *error_code = 0;
    return 1;
}

int omao_fs_writer_write(omao_fs_writer *writer, const uint8_t *bytes,
                         uint32_t length) {
    int error_code;
    return omao_fs_writer_write_with_error(writer, bytes, length, &error_code);
}

int omao_fs_writer_flush(omao_fs_writer *writer, int *error_code) {
    if (error_code == NULL) return 0;
    *error_code = EINVAL;
    if (writer == NULL || writer->closed) return 0;
    if (!omao_fs_revalidate(writer->file)) { *error_code = EIO; return 0; }
    int result;
    do { result = fsync(writer->fd); } while (result != 0 && errno == EINTR);
    if (result != 0) { *error_code = errno; return 0; }
    *error_code = 0;
    return 1;
}

int omao_fs_writer_close_with_error(omao_fs_writer *writer, int *error_code) {
    if (error_code == NULL) return 0;
    *error_code = EINVAL;
    if (writer == NULL) return 0;
    if (writer->closed) {
        *error_code = writer->closed == 1 ? 0 : EIO;
        return writer->closed == 1;
    }
    int fd = writer->fd;
    writer->fd = -1;
    if (close(fd) == 0) {
        writer->closed = 1;
        *error_code = 0;
        return 1;
    }
    *error_code = errno;
    /* A failed close does not prove the OS released the writer. */
    writer->closed = 2;
    return 0;
}

int omao_fs_writer_close(omao_fs_writer *writer) {
    int error_code;
    return omao_fs_writer_close_with_error(writer, &error_code);
}

int omao_fs_writer_remove(omao_fs_writer *writer) {
    if (writer == NULL || writer->closed != 1 || writer->file == NULL ||
        pthread_mutex_lock(&task_mutex) != 0) return 0;
    omao_fs_anchor *file = writer->file;
    size_t index = file->count - 1;
    int result = 0;
    int task_conflict = writer->existing_directory_file
        ? task_owns_directory_or_ancestor(file)
        : task_holds_directory(file, index - 1);
    if (omao_fs_revalidate(file) && !task_conflict)
        result = unlinkat(file->nodes[index - 1].fd, file->nodes[index].name, 0) == 0;
    pthread_mutex_unlock(&task_mutex);
    return result;
}

int omao_fs_writer_free_confirmed(omao_fs_writer *writer) {
    if (writer == NULL) return 0;
    /* Keep the identity anchor if writer release was not confirmed. */
    if (writer->closed != 1) return 0;
    if (pthread_mutex_lock(&task_mutex) != 0) return 0;
    int task_conflict = writer->existing_directory_file
        ? task_owns_directory_or_ancestor(writer->file)
        : task_holds_directory(writer->file, writer->file->count - 2);
    if (task_conflict) {
        pthread_mutex_unlock(&task_mutex);
        return 0;
    }
    struct omao_fs_writer **link = &writers;
    while (*link != NULL && *link != writer) link = &(*link)->next;
    if (*link == NULL) { pthread_mutex_unlock(&task_mutex); return 0; }
    *link = writer->next;
    pthread_mutex_unlock(&task_mutex);
    omao_fs_close(writer->file);
    free(writer);
    return 1;
}

void omao_fs_writer_free(omao_fs_writer *writer) {
    (void)omao_fs_writer_free_confirmed(writer);
}

int omao_fs_remove_owned_directory(omao_fs_anchor *anchor) {
    if (anchor == NULL || !anchor->owned_directory || anchor->count < 2 ||
        pthread_mutex_lock(&task_mutex) != 0) return 0;
    if (!omao_fs_revalidate(anchor)) { pthread_mutex_unlock(&task_mutex); return 0; }
    size_t index = anchor->count - 1;
    if (task_holds_directory(anchor, index) || writer_holds_directory(anchor, index)) {
        pthread_mutex_unlock(&task_mutex);
        return 0;
    }
    if (unlinkat(anchor->nodes[index - 1].fd, anchor->nodes[index].name,
                 AT_REMOVEDIR) != 0) { pthread_mutex_unlock(&task_mutex); return 0; }
    anchor->owned_directory = 0;
    pthread_mutex_unlock(&task_mutex);
    return 1;
}

omao_fs_reader *omao_fs_reader_open(const omao_fs_anchor *directory) {
    if (directory == NULL || !omao_fs_revalidate(directory)) return NULL;
    const struct omao_fs_node *node = &directory->nodes[directory->count - 1];
    struct stat st;
    if (fstat(node->fd, &st) != 0 || !S_ISDIR(st.st_mode)) return NULL;
    int fd = openat(node->fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0) return NULL;
    DIR *stream = fdopendir(fd);
    if (stream == NULL) { close(fd); return NULL; }
    omao_fs_reader *reader = calloc(1, sizeof(*reader));
    if (reader == NULL) { closedir(stream); return NULL; }
    reader->directory = stream;
    reader->device = st.st_dev;
    reader->inode = st.st_ino;
    return reader;
}

int omao_fs_reader_next(const omao_fs_anchor *directory, omao_fs_reader *reader,
                        uint8_t *name, uint32_t capacity) {
    if (directory == NULL || reader == NULL || name == NULL || capacity == 0 ||
        !omao_fs_revalidate(directory)) return 0;
    struct stat current;
    int fd = dirfd(reader->directory);
    if (fstat(fd, &current) != 0 || current.st_dev != reader->device ||
        current.st_ino != reader->inode ||
        !same_object(&current, &directory->nodes[directory->count - 1])) return 0;
    struct dirent *entry;
    do {
        errno = 0;
        entry = readdir(reader->directory);
        if (entry == NULL) return errno == 0 ? 4 : 0;
    } while (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0);
    size_t length = strlen(entry->d_name);
    if (length + 1 > capacity) return 0;
    memcpy(name, entry->d_name, length + 1);
    if (fstatat(fd, entry->d_name, &current, AT_SYMLINK_NOFOLLOW) != 0) return 0;
    if (current.st_dev != directory->nodes[0].device) return 3;
    if (S_ISREG(current.st_mode)) return 1;
    if (S_ISDIR(current.st_mode)) return 2;
    return 3;
}

void omao_fs_reader_close(omao_fs_reader *reader) {
    if (reader == NULL) return;
    closedir(reader->directory);
    free(reader);
}

int omao_fs_match_name(const omao_fs_anchor *directory, const char *requested,
                       uint8_t *actual, uint32_t capacity) {
    if (directory == NULL || !valid_name(requested) || actual == NULL ||
        capacity == 0 || !omao_fs_revalidate(directory)) return 0;
    int parent = directory->nodes[directory->count - 1].fd;
    struct stat target;
    if (fstatat(parent, requested, &target, AT_SYMLINK_NOFOLLOW) != 0)
        return errno == ENOENT ? 2 : 0;
    if (!S_ISREG(target.st_mode) || target.st_dev != directory->nodes[0].device)
        return 0;
    int scan = openat(parent, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (scan < 0) return 0;
    DIR *stream = fdopendir(scan);
    if (stream == NULL) { close(scan); return 0; }
    size_t matches = 0;
    int result = 0;
    struct dirent *entry;
    for (;;) {
        errno = 0;
        entry = readdir(stream);
        if (entry == NULL) {
            if (errno == 0 && matches == 1) result = 1;
            break;
        }
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0)
            continue;
        size_t length = strlen(entry->d_name);
        if (strcmp(entry->d_name, requested) == 0) {
            struct stat exact;
            if (length + 1 <= capacity &&
                fstatat(parent, entry->d_name, &exact, AT_SYMLINK_NOFOLLOW) == 0 &&
                S_ISREG(exact.st_mode) && exact.st_dev == target.st_dev &&
                exact.st_ino == target.st_ino) {
                memcpy(actual, entry->d_name, length + 1);
                result = 1;
            }
            break;
        }
        struct stat candidate;
        if (fstatat(parent, entry->d_name, &candidate, AT_SYMLINK_NOFOLLOW) != 0) break;
        if (S_ISREG(candidate.st_mode) && candidate.st_dev == target.st_dev &&
            candidate.st_ino == target.st_ino) {
            matches++;
            if (matches == 1 && length + 1 <= capacity)
                memcpy(actual, entry->d_name, length + 1);
            else if (length + 1 > capacity) break;
        }
    }
    closedir(stream);
    if (!omao_fs_revalidate(directory)) return 0;
    return result;
}

static omao_fs_anchor *clone_anchor(const omao_fs_anchor *source) {
    if (source == NULL || !omao_fs_revalidate(source)) return NULL;
    omao_fs_anchor *copy = calloc(1, sizeof(*copy));
    if (copy == NULL) return NULL;
    copy->root_path = strdup(source->root_path);
    copy->nodes = calloc(source->count, sizeof(*copy->nodes));
    if (copy->root_path == NULL || copy->nodes == NULL) {
        omao_fs_close(copy);
        return NULL;
    }
    for (size_t i = 0; i < source->count; i++) {
        int fd = fcntl(source->nodes[i].fd, F_DUPFD_CLOEXEC, 0);
        if (fd < 0) { omao_fs_close(copy); return NULL; }
        struct omao_fs_node *node = &copy->nodes[copy->count++];
        node->fd = fd;
        node->device = source->nodes[i].device;
        node->inode = source->nodes[i].inode;
        if (source->nodes[i].name != NULL) {
            node->name = strdup(source->nodes[i].name);
            if (node->name == NULL) { omao_fs_close(copy); return NULL; }
        }
    }
    copy->owned_directory = source->owned_directory;
    copy->direct_writer_used = source->direct_writer_used;
    copy->native_task_used = source->native_task_used;
    if (!omao_fs_revalidate(copy)) { omao_fs_close(copy); return NULL; }
    return copy;
}

static struct omao_fs_task *find_task(int64_t token) {
    for (struct omao_fs_task *task = tasks; task != NULL; task = task->next)
        if (task->token == token) return task;
    return NULL;
}

static int64_t random_task_token(void) {
    int fd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    uint64_t value = 0;
    size_t offset = 0;
    while (offset < sizeof(value)) {
        ssize_t count = read(fd, (uint8_t *)&value + offset, sizeof(value) - offset);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) { close(fd); return 0; }
        offset += (size_t)count;
    }
    close(fd);
    return (int64_t)(value & INT64_MAX);
}

int64_t omao_fs_task_begin(omao_fs_anchor *directory) {
    if (directory == NULL || !directory->owned_directory) return 0;
    if (pthread_mutex_lock(&task_mutex) != 0) return 0;
    if (directory->direct_writer_used || directory->native_task_used ||
        writer_holds_directory(directory, directory->count - 1) ||
        task_holds_directory(directory, directory->count - 1) ||
        !omao_fs_revalidate(directory) ||
        !directory_is_empty(directory->nodes[directory->count - 1].fd)) {
        pthread_mutex_unlock(&task_mutex);
        return 0;
    }
    omao_fs_anchor *copy = clone_anchor(directory);
    if (copy == NULL) { pthread_mutex_unlock(&task_mutex); return 0; }
    struct omao_fs_task *task = calloc(1, sizeof(*task));
    if (task == NULL) { omao_fs_close(copy); pthread_mutex_unlock(&task_mutex); return 0; }
    task->directory = copy;
    for (int attempt = 0; attempt < 8; attempt++) {
        task->token = random_task_token();
        if (task->token != 0 && find_task(task->token) == NULL) break;
        task->token = 0;
    }
    const int64_t token = task->token;
    if (token != 0) {
        directory->native_task_used = 1;
        task->next = tasks;
        tasks = task;
    }
    pthread_mutex_unlock(&task_mutex);
    if (token == 0) { omao_fs_close(copy); free(task); return 0; }
    return token;
}

static int acquire_task_directory(struct omao_fs_task *task, omao_fs_anchor *directory) {
    int fd = -1;
    if (task != NULL && directory != NULL && !task->closing && omao_fs_revalidate(directory)) {
        struct omao_fs_task_lease *lease = calloc(1, sizeof(*lease));
        if (lease != NULL) {
            fd = fcntl(directory->nodes[directory->count - 1].fd,
                       F_DUPFD_CLOEXEC, 0);
            if (fd >= 0) { lease->fd = fd; lease->next = task->leases; task->leases = lease; }
            else free(lease);
        }
    }
    return fd;
}

int omao_fs_task_acquire(int64_t token) {
    if (pthread_mutex_lock(&task_mutex) != 0) return -1;
    struct omao_fs_task *task = find_task(token);
    int fd = acquire_task_directory(task, task == NULL ? NULL : task->directory);
    pthread_mutex_unlock(&task_mutex);
    return fd;
}

int omao_fs_task_prepare_work(int64_t token) {
    if (pthread_mutex_lock(&task_mutex) != 0) return 0;
    struct omao_fs_task *task = find_task(token);
    int result = 0;
    if (task != NULL && !task->closing && task->work == NULL &&
        !task->work_uncertain && omao_fs_revalidate(task->directory)) {
        int parent = task->directory->nodes[task->directory->count - 1].fd;
        if (mkdirat(parent, "work", 0700) == 0) {
            task->work_uncertain = 1;
            task->work = omao_fs_open_child(task->directory, "work", 1);
            if (task->work != NULL) {
                task->work->owned_directory = 1;
                task->work_uncertain = 0;
                result = 1;
            }
        }
    }
    pthread_mutex_unlock(&task_mutex);
    return result;
}

int omao_fs_task_acquire_work(int64_t token) {
    if (pthread_mutex_lock(&task_mutex) != 0) return -1;
    struct omao_fs_task *task = find_task(token);
    int fd = acquire_task_directory(task, task == NULL ? NULL : task->work);
    pthread_mutex_unlock(&task_mutex);
    return fd;
}

int omao_fs_task_release(int64_t token, int descriptor) {
    if (pthread_mutex_lock(&task_mutex) != 0) return 0;
    struct omao_fs_task *task = find_task(token);
    struct omao_fs_task_lease **link = task == NULL ? NULL : &task->leases;
    while (link != NULL && *link != NULL && (*link)->fd != descriptor)
        link = &(*link)->next;
    int result = 0;
    if (link != NULL && *link != NULL && !(*link)->release_uncertain) {
        struct omao_fs_task_lease *lease = *link;
        if (close(lease->fd) == 0) {
            *link = lease->next;
            free(lease);
            result = 1;
        } else {
            /* Never close a potentially reused descriptor on retry. */
            lease->release_uncertain = 1;
        }
    }
    pthread_mutex_unlock(&task_mutex);
    return result;
}

int omao_fs_task_declare_output(int64_t token, const char *name) {
    if (!valid_name(name) || strcmp(name, "work") == 0 ||
        pthread_mutex_lock(&task_mutex) != 0) return 0;
    struct omao_fs_task *task = find_task(token);
    int result = 0;
    if (task != NULL && (!task->closing || task->leases != NULL) && task->output_name == NULL &&
        omao_fs_revalidate(task->directory)) {
        struct stat st;
        int fd = task->directory->nodes[task->directory->count - 1].fd;
        if (fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) != 0 && errno == ENOENT) {
            task->output_name = strdup(name);
            if (task->output_name != NULL) result = 1;
        }
    }
    pthread_mutex_unlock(&task_mutex);
    return result;
}

int omao_fs_task_output_status(int64_t token) {
    if (pthread_mutex_lock(&task_mutex) != 0) return 0;
    struct omao_fs_task *task = find_task(token);
    int result = 0;
    if (task != NULL && task->closing && task->leases == NULL &&
        task->work == NULL && !task->work_uncertain &&
        omao_fs_revalidate(task->directory)) {
        int fd = task->directory->nodes[task->directory->count - 1].fd;
        const char *name = task->output_name;
        if (directory_contains_only(fd, name)) {
            if (name == NULL) {
                result = 1;
            } else {
                struct stat st;
                if (fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0) {
                    if (S_ISREG(st.st_mode) && st.st_nlink == 1) result = 2;
                } else if (errno == ENOENT) {
                    result = 1;
                }
            }
        }
    }
    pthread_mutex_unlock(&task_mutex);
    return result;
}

int omao_fs_task_output_name(int64_t token, uint8_t *name, uint32_t capacity) {
    if (name == NULL || capacity == 0 || pthread_mutex_lock(&task_mutex) != 0) return 0;
    struct omao_fs_task *task = find_task(token);
    int result = 0;
    if (task != NULL && task->closing && task->leases == NULL && task->output_name != NULL) {
        size_t length = strlen(task->output_name);
        if (length + 1 <= capacity) {
            memcpy(name, task->output_name, length + 1);
            result = 1;
        }
    }
    pthread_mutex_unlock(&task_mutex);
    return result;
}

omao_fs_writer *omao_fs_task_take_output(int64_t token) {
    if (pthread_mutex_lock(&task_mutex) != 0) return NULL;
    struct omao_fs_task *task = find_task(token);
    omao_fs_writer *writer = NULL;
    if (task != NULL && task->closing && task->leases == NULL &&
        task->output_name != NULL && !task->output_taken &&
        omao_fs_revalidate(task->directory)) {
        omao_fs_anchor *file = omao_fs_open_child(task->directory, task->output_name, 0);
        struct stat st;
        if (file != NULL && fstat(file->nodes[file->count - 1].fd, &st) == 0 &&
            S_ISREG(st.st_mode) && st.st_nlink == 1) {
            writer = calloc(1, sizeof(*writer));
            if (writer != NULL) {
                writer->fd = -1;
                writer->closed = 1;
                writer->file = file;
                writer->next = writers;
                writers = writer;
                task->output_taken = 1;
                task->output_writer = writer;
                file = NULL;
            }
        }
        omao_fs_close(file);
    }
    pthread_mutex_unlock(&task_mutex);
    return writer;
}

/* Only task-created work trees are eligible. Unknown nodes, links, mounts,
 * multiple hard links, identity changes and excessive depth fail closed. */
static int clean_task_work(int directory_fd, dev_t device, unsigned depth) {
    if (depth > 128) return 0;
    int fd = openat(directory_fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0) return 0;
    DIR *stream = fdopendir(fd);
    if (stream == NULL) { close(fd); return 0; }
    int valid = 1;
    for (;;) {
        errno = 0;
        struct dirent *entry = readdir(stream);
        if (entry == NULL) { if (errno != 0) valid = 0; break; }
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
        struct stat before;
        if (fstatat(directory_fd, entry->d_name, &before, AT_SYMLINK_NOFOLLOW) != 0 ||
            before.st_dev != device) { valid = 0; break; }
        if (S_ISREG(before.st_mode)) {
            int file = openat(directory_fd, entry->d_name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
            struct stat opened;
            struct stat current;
            int safe = file >= 0 && fstat(file, &opened) == 0 &&
                S_ISREG(opened.st_mode) && opened.st_nlink == 1 &&
                opened.st_dev == before.st_dev && opened.st_ino == before.st_ino &&
                fstatat(directory_fd, entry->d_name, &current, AT_SYMLINK_NOFOLLOW) == 0 &&
                current.st_dev == opened.st_dev && current.st_ino == opened.st_ino;
            if (safe) safe = unlinkat(directory_fd, entry->d_name, 0) == 0;
            if (file >= 0) close(file);
            if (!safe) {
                valid = 0;
                break;
            }
        } else if (S_ISDIR(before.st_mode)) {
            int child = openat(directory_fd, entry->d_name,
                               O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
            struct stat opened;
            if (child < 0 || fstat(child, &opened) != 0 ||
                opened.st_dev != before.st_dev || opened.st_ino != before.st_ino) {
                if (child >= 0) close(child);
                valid = 0;
                break;
            }
            int cleaned = clean_task_work(child, device, depth + 1);
            struct stat current;
            if (fstatat(directory_fd, entry->d_name, &current, AT_SYMLINK_NOFOLLOW) != 0 ||
                current.st_dev != opened.st_dev || current.st_ino != opened.st_ino)
                cleaned = 0;
            close(child);
            if (!cleaned || unlinkat(directory_fd, entry->d_name, AT_REMOVEDIR) != 0) {
                valid = 0;
                break;
            }
        } else {
            valid = 0;
            break;
        }
    }
    closedir(stream);
    return valid && directory_is_empty(directory_fd);
}

int omao_fs_task_cleanup_work(int64_t token) {
    if (pthread_mutex_lock(&task_mutex) != 0) return 0;
    struct omao_fs_task *task = find_task(token);
    int result = 0;
    if (task != NULL && task->closing && task->leases == NULL &&
        !task->work_uncertain && task->work == NULL) {
        result = 1;
    } else if (task != NULL && task->closing && task->leases == NULL &&
               !task->work_uncertain && task->work != NULL &&
               omao_fs_revalidate(task->work)) {
        omao_fs_anchor *work = task->work;
        size_t index = work->count - 1;
        if (clean_task_work(work->nodes[index].fd, work->nodes[0].device, 0) &&
            omao_fs_revalidate(work) &&
            unlinkat(work->nodes[index - 1].fd, work->nodes[index].name, AT_REMOVEDIR) == 0) {
            omao_fs_close(work);
            task->work = NULL;
            result = 1;
        }
    }
    pthread_mutex_unlock(&task_mutex);
    return result;
}

int omao_fs_task_end(int64_t token) {
    if (pthread_mutex_lock(&task_mutex) != 0) return 0;
    struct omao_fs_task **link = &tasks;
    while (*link != NULL && (*link)->token != token) link = &(*link)->next;
    int result = 0;
    if (*link != NULL) {
        struct omao_fs_task *task = *link;
        task->closing = 1;
        const char *allowed = task->output_taken ? task->output_name : NULL;
        const int directory_fd = task->directory->nodes[task->directory->count - 1].fd;
        if (task->leases == NULL && task->work == NULL && !task->work_uncertain &&
            omao_fs_revalidate(task->directory) &&
            (!task->output_taken || (task->output_writer != NULL &&
              omao_fs_revalidate(task->output_writer->file))) &&
            directory_contains_only(directory_fd, allowed)) {
            *link = task->next;
            omao_fs_close(task->directory);
            free(task->output_name);
            free(task);
            result = 1;
        }
    }
    pthread_mutex_unlock(&task_mutex);
    return result;
}
