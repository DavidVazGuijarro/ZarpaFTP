#ifndef CurlShim_h
#define CurlShim_h

// libcurl viene incluido en macOS (usr/lib/libcurl.tbd) y es API publica del SDK.
// curl_easy_setopt / curl_easy_getinfo son variadicas y Swift no puede llamarlas,
// asi que las envolvemos en funciones inline con firma fija.

#define CURL_DISABLE_TYPECHECK 1
#include <curl/curl.h>

static inline CURLcode mu_opt_long(CURL *h, CURLoption o, long v) {
    return curl_easy_setopt(h, o, v);
}

static inline CURLcode mu_opt_str(CURL *h, CURLoption o, const char *v) {
    return curl_easy_setopt(h, o, v);
}

static inline CURLcode mu_opt_ptr(CURL *h, CURLoption o, void *v) {
    return curl_easy_setopt(h, o, v);
}

static inline CURLcode mu_opt_off(CURL *h, CURLoption o, curl_off_t v) {
    return curl_easy_setopt(h, o, v);
}

static inline CURLcode mu_opt_slist(CURL *h, CURLoption o, struct curl_slist *v) {
    return curl_easy_setopt(h, o, v);
}

static inline CURLcode mu_set_write(CURL *h, curl_write_callback cb, void *userdata) {
    CURLcode r = curl_easy_setopt(h, CURLOPT_WRITEFUNCTION, cb);
    if (r != CURLE_OK) return r;
    return curl_easy_setopt(h, CURLOPT_WRITEDATA, userdata);
}

static inline CURLcode mu_set_progress(CURL *h, curl_xferinfo_callback cb, void *userdata) {
    CURLcode r = curl_easy_setopt(h, CURLOPT_XFERINFOFUNCTION, cb);
    if (r != CURLE_OK) return r;
    r = curl_easy_setopt(h, CURLOPT_XFERINFODATA, userdata);
    if (r != CURLE_OK) return r;
    return curl_easy_setopt(h, CURLOPT_NOPROGRESS, 0L);
}

static inline CURLcode mu_info_off(CURL *h, CURLINFO i, curl_off_t *out) {
    return curl_easy_getinfo(h, i, out);
}

static inline CURLcode mu_info_long(CURL *h, CURLINFO i, long *out) {
    return curl_easy_getinfo(h, i, out);
}

#endif
