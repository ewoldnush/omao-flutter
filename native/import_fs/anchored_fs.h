#ifndef OMAO_ANCHORED_FS_H
#define OMAO_ANCHORED_FS_H

#include <stdint.h>

#if defined(__GNUC__)
#define OMAO_EXPORT __attribute__((visibility("default"), used))
#else
#define OMAO_EXPORT
#endif

typedef struct omao_fs_anchor omao_fs_anchor;
typedef struct omao_fs_writer omao_fs_writer;
typedef struct omao_fs_reader omao_fs_reader;

/* Records a user root for the lifetime of this process: 1 first, 2 already
 * attempted, 0 identity unavailable. This is not a storage lock. */
OMAO_EXPORT int omao_fs_claim_user_root(const char *path);

/* A root must be supplied by the trusted user-storage owner. */
OMAO_EXPORT omao_fs_anchor *omao_fs_open_root(const char *path);

/* A child is a single exact directory-entry name, never a path. */
OMAO_EXPORT omao_fs_anchor *omao_fs_open_child(
    const omao_fs_anchor *parent, const char *name, int directory);

/* Rechecks the root path and every retained parent/entry/object binding. */
OMAO_EXPORT int omao_fs_revalidate(const omao_fs_anchor *anchor);
OMAO_EXPORT int64_t omao_fs_device(const omao_fs_anchor *anchor);
OMAO_EXPORT int64_t omao_fs_inode(const omao_fs_anchor *anchor);
OMAO_EXPORT int64_t omao_fs_parent_inode(const omao_fs_anchor *anchor);
OMAO_EXPORT void omao_fs_close(omao_fs_anchor *anchor);

/* Name ownership is acquired only when mkdirat/O_EXCL succeeds. */
OMAO_EXPORT omao_fs_anchor *omao_fs_mkdir_owned(
    const omao_fs_anchor *parent, const char *name, int *created);
OMAO_EXPORT omao_fs_writer *omao_fs_create_owned_file(
    omao_fs_anchor *directory, const char *name, int *created);
/* Existing anchored directory; status: 1 created, 2 conflict, 3 error before
 * creation, 4 created but identity/ownership could not be confirmed.
 * error_code is the original errno where available, otherwise EIO/EINVAL. */
OMAO_EXPORT omao_fs_writer *omao_fs_create_exclusive_file_in_existing_directory(
    omao_fs_anchor *directory, const char *name, int *status, int *error_code);
OMAO_EXPORT int omao_fs_writer_write(
    omao_fs_writer *writer, const uint8_t *bytes, uint32_t length);
OMAO_EXPORT int omao_fs_writer_write_with_error(
    omao_fs_writer *writer, const uint8_t *bytes, uint32_t length, int *error_code);
OMAO_EXPORT int omao_fs_writer_flush(omao_fs_writer *writer, int *error_code);
OMAO_EXPORT int omao_fs_writer_close(omao_fs_writer *writer);
OMAO_EXPORT int omao_fs_writer_close_with_error(omao_fs_writer *writer, int *error_code);
OMAO_EXPORT int omao_fs_writer_remove(omao_fs_writer *writer);
OMAO_EXPORT void omao_fs_writer_free(omao_fs_writer *writer);
OMAO_EXPORT int omao_fs_writer_free_confirmed(omao_fs_writer *writer);
OMAO_EXPORT int omao_fs_remove_owned_directory(omao_fs_anchor *anchor);

/* next: 1 regular file, 2 directory, 3 unsupported/link, 4 end, 0 error. */
OMAO_EXPORT omao_fs_reader *omao_fs_reader_open(const omao_fs_anchor *directory);
OMAO_EXPORT int omao_fs_reader_next(const omao_fs_anchor *directory,
    omao_fs_reader *reader, uint8_t *name, uint32_t capacity);
OMAO_EXPORT void omao_fs_reader_close(omao_fs_reader *reader);

/* 1 exact actual name, 2 absent, 0 unconfirmed or ambiguous. */
OMAO_EXPORT int omao_fs_match_name(const omao_fs_anchor *directory,
    const char *requested, uint8_t *actual, uint32_t capacity);

/* A task token retains an owned directory. Native consumers must not close
 * the borrowed descriptor directly; after their task and every descriptor
 * they duplicated have exited, release it through omao_fs_task_release. */
OMAO_EXPORT int64_t omao_fs_task_begin(omao_fs_anchor *directory);
OMAO_EXPORT int omao_fs_task_acquire(int64_t token);
OMAO_EXPORT int omao_fs_task_prepare_work(int64_t token);
OMAO_EXPORT int omao_fs_task_acquire_work(int64_t token);
OMAO_EXPORT int omao_fs_task_release(int64_t token, int descriptor);
/* The task declares its exact output before the native producer creates it. */
OMAO_EXPORT int omao_fs_task_declare_output(int64_t token, const char *name);
/* 1 absent, 2 present, 0 unconfirmed; available after borrowers exit. */
OMAO_EXPORT int omao_fs_task_output_status(int64_t token);
OMAO_EXPORT int omao_fs_task_output_name(int64_t token, uint8_t *name, uint32_t capacity);
/* Only available after retirement was requested and all borrowers exited. */
OMAO_EXPORT omao_fs_writer *omao_fs_task_take_output(int64_t token);
OMAO_EXPORT int omao_fs_task_cleanup_work(int64_t token);
/* Refuses new acquisitions and succeeds only after every borrower has exited. */
OMAO_EXPORT int omao_fs_task_end(int64_t token);

#endif
