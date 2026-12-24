#include <jni.h>

#include "anchored_fs.h"

JNIEXPORT jint JNICALL
Java_com_erotouch_omao_NativeOutputAccess_acquire(JNIEnv *env, jobject instance,
                                                   jlong token) {
    (void)env;
    (void)instance;
    return (jint)omao_fs_task_acquire((int64_t)token);
}

JNIEXPORT jboolean JNICALL
Java_com_erotouch_omao_NativeOutputAccess_prepareWork(JNIEnv *env, jobject instance,
                                                       jlong token) {
    (void)env;
    (void)instance;
    return omao_fs_task_prepare_work((int64_t)token) ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jint JNICALL
Java_com_erotouch_omao_NativeOutputAccess_acquireWork(JNIEnv *env, jobject instance,
                                                      jlong token) {
    (void)env;
    (void)instance;
    return (jint)omao_fs_task_acquire_work((int64_t)token);
}

JNIEXPORT jboolean JNICALL
Java_com_erotouch_omao_NativeOutputAccess_declareOutput(JNIEnv *env, jobject instance,
                                                        jlong token, jstring name) {
    (void)instance;
    if (name == NULL) return JNI_FALSE;
    const char *value = (*env)->GetStringUTFChars(env, name, NULL);
    if (value == NULL) return JNI_FALSE;
    int result = omao_fs_task_declare_output((int64_t)token, value);
    (*env)->ReleaseStringUTFChars(env, name, value);
    return result ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jboolean JNICALL
Java_com_erotouch_omao_NativeOutputAccess_release(JNIEnv *env, jobject instance,
                                                   jlong token, jint fd) {
    (void)env;
    (void)instance;
    return omao_fs_task_release((int64_t)token, (int)fd) ? JNI_TRUE : JNI_FALSE;
}
