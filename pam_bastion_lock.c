#include <errno.h>
#include <fcntl.h>
#include <security/pam_ext.h>
#include <security/pam_modules.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <syslog.h>
#include <unistd.h>

#define LOCK_PREFIX "/var/lib/bastion/totp/.lock-"
#define LOCK_DATA "pam_bastion_lock.fd"

static void close_lock(pam_handle_t *pamh, void *data, int status)
{
    (void)pamh;
    (void)status;
    int *fd = data;
    close(*fd);
    free(fd);
}

int pam_sm_authenticate(pam_handle_t *pamh, int flags, int argc, const char **argv)
{
    (void)flags;
    if (argc != 1)
        return PAM_SERVICE_ERR;
    if (strcmp(argv[0], "release") == 0)
        return pam_set_data(pamh, LOCK_DATA, NULL, NULL);
    if (strcmp(argv[0], "acquire") != 0)
        return PAM_SERVICE_ERR;

    const char *user;
    if (pam_get_user(pamh, &user, NULL) != PAM_SUCCESS || user == NULL ||
        user[0] < 'a' || user[0] > 'z' || strlen(user) > 32 ||
        user[strspn(user, "abcdefghijklmnopqrstuvwxyz0123456789_-")] != '\0')
        return PAM_USER_UNKNOWN;

    // The verifier replaces its state file on each update. Lock a stable
    // sibling on the same private volume, including across bastion instances.
    char path[sizeof(LOCK_PREFIX) + 32];
    snprintf(path, sizeof(path), LOCK_PREFIX "%s", user);
    int fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd == -1) {
        pam_syslog(pamh, LOG_ERR, "opening TOTP lock for %s: %m", user);
        return PAM_SYSTEM_ERR;
    }
    if (flock(fd, LOCK_EX | LOCK_NB) == -1) {
        if (errno != EWOULDBLOCK)
            pam_syslog(pamh, LOG_ERR, "locking TOTP state for %s: %m", user);
        close(fd);
        return PAM_AUTH_ERR;
    }

    // Replacing this PAM data releases the lock immediately after verification.
    // PAM cleanup or process exit also releases it on interrupted logins.
    int *held = malloc(sizeof(*held));
    if (held == NULL) {
        close(fd);
        return PAM_BUF_ERR;
    }
    *held = fd;
    int status = pam_set_data(pamh, LOCK_DATA, held, close_lock);
    if (status != PAM_SUCCESS)
        close_lock(pamh, held, status);
    return status;
}

int pam_sm_setcred(pam_handle_t *pamh, int flags, int argc, const char **argv)
{
    (void)pamh;
    (void)flags;
    (void)argc;
    (void)argv;
    return PAM_SUCCESS;
}
