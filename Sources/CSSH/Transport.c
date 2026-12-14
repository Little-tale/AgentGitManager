#include "AGM.h"
#include <git2.h>
#include <pthread.h>
#include <string.h>
#include <stdio.h>

static pthread_once_t once = PTHREAD_ONCE_INIT;
static void start(void) {
    git_libgit2_init();
    git_libgit2_opts(GIT_OPT_SET_SERVER_CONNECT_TIMEOUT, 15000);
    git_libgit2_opts(GIT_OPT_SET_SERVER_TIMEOUT, 60000);
    git_libgit2_opts(GIT_OPT_SET_SEARCH_PATH, GIT_CONFIG_LEVEL_GLOBAL, "/var/empty");
    git_libgit2_opts(GIT_OPT_SET_SEARCH_PATH, GIT_CONFIG_LEVEL_SYSTEM, "/var/empty");
    git_libgit2_opts(GIT_OPT_SET_SEARCH_PATH, GIT_CONFIG_LEVEL_XDG, "/var/empty");
}
typedef struct {
    const char *pin, *secret, *expected, *url;
    const agm_identity *identity;
    unsigned char *hash;
    int verified, attempted, failure, updated;
} Context;

static int verify(git_cert *cert, int valid, const char *host, void *payload) {
    Context *c = payload;
    if (!strncmp(c->url, "https://", 8)) {
        c->verified = valid && cert && cert->cert_type == GIT_CERT_X509 &&
            host && !strcmp(host, "github.com");
        c->failure = c->verified ? 0 : 2;
        return c->verified ? 0 : -1;
    }
    git_cert_hostkey *key = (git_cert_hostkey *)cert;
    c->failure = 2;
    if (cert->cert_type != GIT_CERT_HOSTKEY_LIBSSH2 || !(key->type & GIT_CERT_SSH_SHA256)) return -1;
    memcpy(c->hash, key->hash_sha256, 32);
    if (!*c->pin) { c->failure = 1; return -1; }
    char actual[65];
    for (int i=0; i<32; i++) snprintf(actual+2*i, 3, "%02x", c->hash[i]);
    if (strcmp(actual,c->pin)) return -1;
    c->verified = 1;
    c->failure = 0;
    return 0;
}
static int sign_selected(LIBSSH2_SESSION *session, unsigned char **sig, size_t *length,
                         const unsigned char *data, size_t count, void **payload) {
    const agm_identity *key = *payload;
    return key->sign(key->context, sig, length, data, count);
}

static int credentials(git_credential **out,const char *url,const char *user,unsigned types,void *payload) {
    Context *c = payload;
    c->failure = 3;
    if (!c->verified || strcmp(url,c->url) || c->attempted) return -1;
    if (!strncmp(c->url, "https://github.com/", 19)) user = "x-access-token";
    if (!user) return -1;

    c->attempted = 1;
    int rc;
    if (c->identity && (types & GIT_CREDENTIAL_SSH_CUSTOM)) {
        rc = git_credential_ssh_custom_new(out, user, (const char *)c->identity->blob,
            c->identity->length, sign_selected, (void *)c->identity);
    } else if (!c->identity && c->secret && (types & GIT_CREDENTIAL_USERPASS_PLAINTEXT)) {
        rc = git_credential_userpass_plaintext_new(out, user, c->secret);
    } else {
        return -1;
    }
    if (!rc) c->failure = 0;
    return rc;
}
static int negotiate(const git_push_update **updates,size_t count,void *payload) {
    Context *c=payload;
    char oid[GIT_OID_HEXSZ+1];
    if (count!=1 || (*c->expected && strcmp(git_oid_tostr(oid,sizeof oid,&updates[0]->src),c->expected))) {
        c->failure=4;
        return -1;
    }
    return 0;
}
static int result(const char *ref,const char *status,void *payload) {
    Context *c=payload;
    c->updated=1;
    if (status) c->failure=5;
    return 0;
}
int agm_transport(int mode,const char *bare,const char *url,const char *pin,
 const char *secret,const agm_identity *identity,const char *spec,const char *expected,unsigned char *fingerprint) {
    pthread_once(&once,start);
    Context c={pin,secret,expected,url,identity,fingerprint,0,0,0,0};
    git_repository *repo=NULL;
    git_remote *remote=NULL;
    git_remote_callbacks callbacks=GIT_REMOTE_CALLBACKS_INIT;
    callbacks.credentials=credentials;
    callbacks.certificate_check=verify;
    callbacks.payload=&c;
    git_remote_create_options create=GIT_REMOTE_CREATE_OPTIONS_INIT;
    int rc=git_repository_open_bare(&repo,bare);
    if (rc<0) goto done;
    create.repository=repo;
    create.flags=GIT_REMOTE_CREATE_SKIP_INSTEADOF;
    rc=git_remote_create_with_opts(&remote,url,&create);
    if (rc<0) goto done;
    char *item=(char *)spec;
    git_strarray specs={&item,1};
    if (mode==3) {
        git_push_options opts=GIT_PUSH_OPTIONS_INIT;
        callbacks.push_negotiation=negotiate;
        callbacks.push_update_reference=result;
        opts.follow_redirects=GIT_REMOTE_REDIRECT_NONE;
        opts.callbacks=callbacks;
        rc=git_remote_push(remote,&specs,&opts);
        if (!c.failure && (rc==GIT_ENONFASTFORWARD || (!rc && !c.updated))) c.failure=5;
    } else if (mode==2) {
        git_fetch_options opts=GIT_FETCH_OPTIONS_INIT;
        opts.follow_redirects=GIT_REMOTE_REDIRECT_NONE;
        opts.callbacks=callbacks;
        opts.download_tags=GIT_REMOTE_DOWNLOAD_TAGS_NONE;
        rc=git_remote_fetch(remote,&specs,&opts,NULL);
    } else {
        git_remote_connect_options opts=GIT_REMOTE_CONNECT_OPTIONS_INIT;
        opts.follow_redirects=GIT_REMOTE_REDIRECT_NONE;
        opts.callbacks=callbacks;
        rc=git_remote_connect_ext(remote,GIT_DIRECTION_FETCH,&opts);
    }
done:
    git_remote_free(remote);
    git_repository_free(repo);
    if (c.failure) return c.failure;
    if (rc==GIT_EAUTH || (rc==0 && !c.attempted && strncmp(url,"https://",8))) return 3;
    return rc<0 || !c.verified ? 6 : 0;
}
