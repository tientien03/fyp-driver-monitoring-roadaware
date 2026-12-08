// On-device Qwen2.5-1.5B-Instruct (GGUF) via llama.cpp, for driving tips.
// JNI bridge for com.example.driver_monitoring.LlmChannel.
//
// Only aggregated session totals are passed in as text; no camera frames or
// face data. Output is constrained by a GBNF grammar to the JSON shape the
// app expects, so the small model cannot return an unreadable answer.
#include <android/log.h>
#include <jni.h>

#include <mutex>
#include <string>
#include <vector>

#if ROADAWARE_HAS_LLM
#include "llama.h"
#endif

#define LOG_TAG "RoadAwareLlm"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, LOG_TAG, __VA_ARGS__)

#define JNI_FN(name) Java_com_example_driver_1monitoring_LlmChannel_##name

namespace {

std::mutex g_lock;

#if ROADAWARE_HAS_LLM
llama_model* g_model = nullptr;
llama_context* g_ctx = nullptr;
bool g_backend_ready = false;

void release_locked() {
    if (g_ctx) llama_free(g_ctx);
    if (g_model) llama_model_free(g_model);
    g_ctx = nullptr;
    g_model = nullptr;
}

std::string jstring_to_std(JNIEnv* env, jstring value) {
    const char* chars = env->GetStringUTFChars(value, nullptr);
    std::string out(chars ? chars : "");
    if (chars) env->ReleaseStringUTFChars(value, chars);
    return out;
}

// Applies the model's own chat template (ChatML for Qwen2.5).
bool format_chat(const std::string& system, const std::string& user, std::string& out) {
    const char* tmpl = llama_model_chat_template(g_model, nullptr);
    llama_chat_message messages[2] = {
        {"system", system.c_str()},
        {"user", user.c_str()},
    };
    std::vector<char> buf(system.size() + user.size() + 512);
    int32_t n = llama_chat_apply_template(tmpl, messages, 2, true, buf.data(),
                                          static_cast<int32_t>(buf.size()));
    if (n < 0) return false;
    if (n > static_cast<int32_t>(buf.size())) {
        buf.resize(n);
        n = llama_chat_apply_template(tmpl, messages, 2, true, buf.data(), n);
        if (n < 0) return false;
    }
    out.assign(buf.data(), n);
    return true;
}
#endif

} // namespace

extern "C" {

JNIEXPORT jboolean JNICALL JNI_FN(nativeIsAvailable)(JNIEnv*, jobject) {
    return ROADAWARE_HAS_LLM ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jboolean JNICALL JNI_FN(nativeLoad)(JNIEnv* env, jobject, jstring path,
                                             jint threads) {
#if ROADAWARE_HAS_LLM
    std::lock_guard<std::mutex> guard(g_lock);
    if (g_model && g_ctx) return JNI_TRUE;
    if (!g_backend_ready) {
        llama_backend_init();
        g_backend_ready = true;
    }
    release_locked();
    const std::string model_path = jstring_to_std(env, path);

    llama_model_params model_params = llama_model_default_params();
    model_params.n_gpu_layers = 0; // CPU only
    g_model = llama_model_load_from_file(model_path.c_str(), model_params);
    if (!g_model) {
        LOGW("Could not load %s", model_path.c_str());
        return JNI_FALSE;
    }

    llama_context_params ctx_params = llama_context_default_params();
    ctx_params.n_ctx = 2048;
    ctx_params.n_batch = 512;
    ctx_params.n_threads = threads > 0 ? threads : 4;
    ctx_params.n_threads_batch = ctx_params.n_threads;
    g_ctx = llama_init_from_model(g_model, ctx_params);
    if (!g_ctx) {
        LOGW("Could not create llama context");
        release_locked();
        return JNI_FALSE;
    }
    LOGI("LLM loaded (%d threads)", ctx_params.n_threads);
    return JNI_TRUE;
#else
    (void)env;
    (void)path;
    (void)threads;
    return JNI_FALSE;
#endif
}

// Returns the generated text, or null on failure.
JNIEXPORT jstring JNICALL JNI_FN(nativeGenerate)(JNIEnv* env, jobject, jstring system,
                                                jstring user, jstring grammar,
                                                jint max_tokens) {
#if ROADAWARE_HAS_LLM
    std::lock_guard<std::mutex> guard(g_lock);
    if (!g_model || !g_ctx) return nullptr;

    std::string prompt;
    if (!format_chat(jstring_to_std(env, system), jstring_to_std(env, user), prompt)) {
        LOGW("Chat template failed");
        return nullptr;
    }
    const llama_vocab* vocab = llama_model_get_vocab(g_model);

    // Tokenise the formatted prompt (special tokens like <|im_start|> parsed).
    const int32_t n_needed = -llama_tokenize(vocab, prompt.c_str(),
                                             static_cast<int32_t>(prompt.size()),
                                             nullptr, 0, true, true);
    std::vector<llama_token> tokens(n_needed > 0 ? n_needed : 0);
    if (tokens.empty() ||
        llama_tokenize(vocab, prompt.c_str(), static_cast<int32_t>(prompt.size()),
                       tokens.data(), static_cast<int32_t>(tokens.size()), true,
                       true) < 0) {
        LOGW("Tokenisation failed");
        return nullptr;
    }
    const int32_t n_ctx = static_cast<int32_t>(llama_n_ctx(g_ctx));
    if (static_cast<int32_t>(tokens.size()) + max_tokens >= n_ctx) {
        LOGW("Prompt too long: %zu tokens", tokens.size());
        return nullptr;
    }

    // Fresh conversation for every request.
    llama_memory_clear(llama_get_memory(g_ctx), true);
    for (size_t i = 0; i < tokens.size(); i += 512) {
        const int32_t n = static_cast<int32_t>(std::min<size_t>(512, tokens.size() - i));
        if (llama_decode(g_ctx, llama_batch_get_one(tokens.data() + i, n)) != 0) {
            LOGW("Prompt decode failed");
            return nullptr;
        }
    }

    // Grammar-constrained greedy decoding: repeatable, always valid JSON.
    llama_sampler* sampler = llama_sampler_chain_init(llama_sampler_chain_default_params());
    const std::string grammar_text = jstring_to_std(env, grammar);
    llama_sampler* grammar_sampler =
        llama_sampler_init_grammar(vocab, grammar_text.c_str(), "root");
    if (!grammar_sampler) {
        LOGW("Grammar could not be parsed");
        llama_sampler_free(sampler);
        return nullptr;
    }
    llama_sampler_chain_add(sampler, grammar_sampler);
    llama_sampler_chain_add(sampler, llama_sampler_init_greedy());

    std::string output;
    char piece[256];
    for (int32_t i = 0; i < max_tokens; ++i) {
        llama_token token = llama_sampler_sample(sampler, g_ctx, -1);
        if (llama_vocab_is_eog(vocab, token)) break;
        const int32_t len = llama_token_to_piece(vocab, token, piece, sizeof(piece), 0, false);
        if (len > 0) output.append(piece, len);
        if (llama_decode(g_ctx, llama_batch_get_one(&token, 1)) != 0) {
            LOGW("Decode failed at token %d", i);
            break;
        }
    }
    llama_sampler_free(sampler);
    return env->NewStringUTF(output.c_str());
#else
    (void)env;
    (void)system;
    (void)user;
    (void)grammar;
    (void)max_tokens;
    return nullptr;
#endif
}

JNIEXPORT void JNICALL JNI_FN(nativeRelease)(JNIEnv*, jobject) {
#if ROADAWARE_HAS_LLM
    std::lock_guard<std::mutex> guard(g_lock);
    release_locked();
#endif
}

} // extern "C"
