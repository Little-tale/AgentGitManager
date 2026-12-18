#pragma once
#include <stddef.h>
typedef int (*agm_sign_fn)(void *, unsigned char **, size_t *, const unsigned char *, size_t);
typedef struct {
    const unsigned char *blob;
    size_t length;
    agm_sign_fn sign;
    void *context;
} agm_identity;

int agm_agent_request(const unsigned char *request, size_t count, unsigned char **reply, size_t *length);

typedef void (*agm_tip_fn)(void *context, const char *ref, const char *oid, const char *previous);

typedef int (*agm_pre_push_fn)(void *context, const char *previous);

// 0 probe host key, 1 read-only authentication, 2 fetch, 3 push
int agm_transport(int mode, const char *gitdir, const char *url, const char *pin,
 const char *secret, const agm_identity *identity, const char *spec, const char *expected, unsigned char *fingerprint,
 agm_tip_fn tip, void *context, agm_pre_push_fn pre_push, void *hook_context);

