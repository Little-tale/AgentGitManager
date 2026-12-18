#include "AGM.h"
#include <git2.h>
#include <git2/sys/repository.h>
#include <pthread.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>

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
    const char *pin, *secret, *expected, *url, *spec;
    const agm_identity *identity;
    unsigned char *hash;
    int verified, attempted, failure, updated;
    agm_pre_push_fn pre_push;
    void *hook_context;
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
    // The server's old tip is src; dst is the actual commit selected by libgit2.
    const char *approved = c->spec + (c->spec[0] == '+');
    if (strlen(approved) <= GIT_OID_HEXSZ || approved[GIT_OID_HEXSZ] != ':' ||
        count != 1 || strncmp(git_oid_tostr(oid, sizeof oid, &updates[0]->dst), approved, GIT_OID_HEXSZ) ||
        strcmp(updates[0]->dst_refname, approved + GIT_OID_HEXSZ + 1) ||
        (*c->expected && strcmp(git_oid_tostr(oid, sizeof oid, &updates[0]->src), c->expected))) {
        c->failure=4;
        return -1;
    }
    // Run after lease validation and before sending any objects or ref updates.
    if (c->pre_push && !git_oid_equal(&updates[0]->src, &updates[0]->dst)) {
        git_oid_tostr(oid, sizeof oid, &updates[0]->src);
        if (c->pre_push(c->hook_context, oid)) {
            c->failure=8;
            return -1;
        }
    }
    return 0;
}
static int result(const char *ref,const char *status,void *payload) {
    Context *c=payload;
    c->updated=1;
    if (status) c->failure=5;
    return 0;
}
// Keep FETCH_HEAD and all local refs untouched until Swift revalidates the project.
static int collect_tips(git_repository *repo, git_remote *remote, agm_tip_fn tip, void *context) {
    const git_remote_head **heads;
    size_t count;
    if (!tip || git_remote_ls(&heads, &count, remote) < 0) return -1;

    for (size_t i = 0; i < count; i++) {
        const git_remote_head *head = heads[i];
        const char *name = head->name;
        if (strncmp(name, "refs/heads/", 11) || !strcmp(name, "refs/heads/HEAD")) continue;

        int valid = 0;
        git_commit *commit = NULL;
        if (git_reference_name_is_valid(&valid, name) < 0 || !valid ||
            git_commit_lookup(&commit, repo, &head->oid) < 0) return -1;
        git_commit_free(commit);

        char *ref = NULL;
        if (asprintf(&ref, "refs/remotes/origin/%s", name + 11) < 0) return -1;

        git_reference *old = NULL;
        int rc = git_reference_lookup(&old, repo, ref);
        if ((rc && rc != GIT_ENOTFOUND) || (old && !git_reference_target(old))) {
            git_reference_free(old);
            free(ref);
            return -1;
        }

        // A concurrent writer must not be overwritten between lookup and update-ref.
        if (!old || !git_oid_equal(git_reference_target(old), &head->oid)) {
            char oid[GIT_OID_HEXSZ + 1], previous[GIT_OID_HEXSZ + 1];
            git_oid zero = {{0}};
            git_oid_tostr(oid, sizeof oid, &head->oid);
            git_oid_tostr(previous, sizeof previous, old ? git_reference_target(old) : &zero);
            tip(context, ref, oid, previous);
        }
        git_reference_free(old);
        free(ref);
    }
    return 0;
}

int agm_transport(int mode,const char *gitdir,const char *url,const char *pin,
 const char *secret,const agm_identity *identity,const char *spec,const char *expected,unsigned char *fingerprint,
 agm_tip_fn tip, void *context, agm_pre_push_fn pre_push, void *hook_context) {
    pthread_once(&once,start);
    Context c={pin,secret,expected,url,spec,identity,fingerprint,0,0,0,0,pre_push,hook_context};
    git_config *isolated = NULL;
    git_repository *repo=NULL;
    git_remote *remote=NULL;
    git_remote_callbacks callbacks=GIT_REMOTE_CALLBACKS_INIT;
    callbacks.credentials=credentials;
    callbacks.certificate_check=verify;
    callbacks.payload=&c;
    git_remote_create_options create=GIT_REMOTE_CREATE_OPTIONS_INIT;
    int rc = 0;
    if (mode == 2 || mode == 3) {
        // Open this exact .git directory without searching parents or touching the worktree.
        // Use an in-memory config for transport; never modify the project's config.
        if (git_repository_open_bare(&repo, gitdir) < 0 ||
            git_config_new(&isolated) < 0 || git_repository_set_config(repo, isolated) < 0) {
            c.failure = 7;
            goto done;
        }
    }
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
        rc=git_remote_upload(remote,&specs,&opts);
        if (!c.failure && (rc==GIT_ENONFASTFORWARD || (!rc && !c.updated))) c.failure=5;
    } else if (mode==2) {
        git_fetch_options opts=GIT_FETCH_OPTIONS_INIT;
        opts.follow_redirects=GIT_REMOTE_REDIRECT_NONE;
        opts.callbacks=callbacks;
        opts.download_tags=GIT_REMOTE_DOWNLOAD_TAGS_NONE;
        rc=git_remote_download(remote,&specs,&opts);
        if (!rc && !c.failure && collect_tips(repo, remote, tip, context) < 0) c.failure = 7;
    } else {
        git_remote_connect_options opts=GIT_REMOTE_CONNECT_OPTIONS_INIT;
        opts.follow_redirects=GIT_REMOTE_REDIRECT_NONE;
        opts.callbacks=callbacks;
        rc=git_remote_connect_ext(remote,GIT_DIRECTION_FETCH,&opts);
    }
done:
    git_remote_free(remote);
    git_repository_free(repo);
    git_config_free(isolated);
    if (c.failure) return c.failure;
    if (rc==GIT_EAUTH || (rc==0 && !c.attempted && strncmp(url,"https://",8))) return 3;
    return rc<0 || !c.verified ? 6 : 0;
}
