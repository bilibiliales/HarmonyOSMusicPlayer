#include "napi/native_api.h"
#include "ohaudiosuite/native_audio_suite_engine.h"
#include "multimedia/player_framework/native_avsource.h"
#include "multimedia/player_framework/native_avdemuxer.h"
#include "multimedia/player_framework/native_avcodec_audiocodec.h"
#include "multimedia/player_framework/native_avbuffer.h"
#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstring>
#include <fcntl.h>
#include <memory>
#include <mutex>
#include <stdexcept>
#include <string>
#include <thread>
#include <unordered_map>
#include <unistd.h>
#include <sys/stat.h>
#include <vector>

namespace {
constexpr size_t MAX_CACHE_BYTES = 256 * 1024 * 1024;
constexpr int OUTPUT_RATE = 48000;
constexpr int OUTPUT_CHANNELS = 2;
std::mutex jobsMutex;
std::mutex renderMutex;
std::unordered_map<int, std::shared_ptr<std::atomic_bool>> cancellations;

void Check(bool condition, const char *message)
{
    if (!condition) { throw std::runtime_error(message); }
}
void Suite(OH_AudioSuite_Result result, const char *message)
{
    if (result != AUDIOSUITE_SUCCESS) {
        throw std::runtime_error(std::string(message) + " (Audio Suite " + std::to_string(result) + ")");
    }
}
struct Config {
    int type = 201;
    int variant = 0;
    OH_EqualizerFrequencyBandGains gains {};
    float vocalMix = 1;
    float pitch = 1;
    float tempo = 1;
    float x = 0;
    float y = 0;
    float z = 1;
    float radius = 2;
    int angle = 90;
    int rotationTime = 10;
    int gender = 1;
    int direction = 1;
    float voicePitch = 0;
    std::string mixUri;
};
struct Job {
    napi_async_work work = nullptr;
    napi_env ownerEnv = nullptr;
    bool outputCreated = false;
    napi_deferred deferred = nullptr;
    int id = 0;
    std::string uri;
    std::string output;
    std::string error;
    int inputFd = -1;
    int64_t inputLength = 0;
    Config config;
    std::shared_ptr<std::atomic_bool> cancelled = std::make_shared<std::atomic_bool>(false);
    ~Job() {
        if (ownerEnv) {
            if (work) { napi_delete_async_work(ownerEnv, work); }
            std::lock_guard<std::mutex> lock(jobsMutex);
            const auto found = cancellations.find(id);
            if (found != cancellations.end() && found->second == cancelled) { cancellations.erase(found); }
        }
        if (inputFd >= 0) { close(inputFd); }
    }
    void CheckCancelled() const
    {
        Check(!cancelled->load(), "音效处理已取消");
    }
};

// Decoder and suite processing stay on the NAPI worker. No ArkTS callback waits
// for PCM, and every codec query has a timeout so cancellation is observable.
class Decoder {
public:
    OH_AVSource *source = nullptr;
    OH_AVDemuxer *demuxer = nullptr;
    OH_AVCodec *codec = nullptr;
    OH_AVFormat *trackFormat = nullptr;
    int inputFd = -1;
    int rate = 0;
    int channels = 0;
    int64_t durationUs = 0;
    uint32_t track = 0;
    bool inputFinished = false;
    bool outputFinished = false;
    std::vector<uint8_t> pcm;
    size_t pcmOffset = 0;
    Job &job;

    explicit Decoder(Job &owner) : job(owner) {}
    ~Decoder()
    {
        if (codec) { OH_AudioCodec_Stop(codec); OH_AudioCodec_Destroy(codec); }
        if (trackFormat) { OH_AVFormat_Destroy(trackFormat); }
        if (demuxer) { OH_AVDemuxer_Destroy(demuxer); }
        if (source) { OH_AVSource_Destroy(source); }
        if (inputFd >= 0) { close(inputFd); }
    }
    void Open()
    {
        job.CheckCancelled();
        if (job.inputFd >= 0) {
            inputFd = dup(job.inputFd);
            Check(inputFd >= 0, "无法复制本地音频句柄");
            struct stat info {};
            Check(fstat(inputFd, &info) == 0, "无法读取音频大小");
            const int64_t size = job.inputLength > 0 ? job.inputLength : info.st_size;
            source = OH_AVSource_CreateWithFD(inputFd, 0, size);
        } else {
            std::vector<char> uri(job.uri.begin(), job.uri.end());
            uri.push_back('\0');
            source = OH_AVSource_CreateWithURI(uri.data());
        }
        Check(source, "音效解码器无法打开音频，当前格式或地址不受支持");
        OH_AVFormat *format = OH_AVSource_GetSourceFormat(source);
        Check(format, "无法读取音频格式");
        int count = 0;
        OH_AVFormat_GetIntValue(format, OH_MD_KEY_TRACK_COUNT, &count);
        OH_AVFormat_GetLongValue(format, OH_MD_KEY_DURATION, &durationUs);
        OH_AVFormat_Destroy(format);
        for (int index = 0; index < count; ++index) {
            auto candidate = OH_AVSource_GetTrackFormat(source, index);
            int kind = -1;
            if (candidate && OH_AVFormat_GetIntValue(candidate, OH_MD_KEY_TRACK_TYPE, &kind) && kind == MEDIA_TYPE_AUD) {
                trackFormat = candidate;
                track = static_cast<uint32_t>(index);
                break;
            }
            if (candidate) { OH_AVFormat_Destroy(candidate); }
        }
        Check(trackFormat, "音频文件没有可处理的音轨");
        const char *mime = nullptr;
        Check(OH_AVFormat_GetStringValue(trackFormat, OH_MD_KEY_CODEC_MIME, &mime), "音频编码未知");
        OH_AVFormat_GetIntValue(trackFormat, OH_MD_KEY_AUD_SAMPLE_RATE, &rate);
        OH_AVFormat_GetIntValue(trackFormat, OH_MD_KEY_AUD_CHANNEL_COUNT, &channels);
        Check(rate > 0 && channels >= 1 && channels <= 2, "音效目前支持单声道和立体声音频");
        if (durationUs > 0) {
            const double outputBytes = static_cast<double>(durationUs) / 1000000 * OUTPUT_RATE * OUTPUT_CHANNELS * 2;
            Check(outputBytes < MAX_CACHE_BYTES - 44, "这段音频过长，超过音效缓存上限（256 MB）");
        }
        demuxer = OH_AVDemuxer_CreateWithSource(source);
        Check(demuxer && OH_AVDemuxer_SelectTrackByID(demuxer, track) == AV_ERR_OK, "无法创建音频解复用器");
        codec = OH_AudioCodec_CreateByMime(mime, false);
        Check(codec, "系统不支持该音频的 Native 解码");
        Check(OH_AVFormat_SetIntValue(trackFormat, OH_MD_KEY_ENABLE_SYNC_MODE, 1), "无法启用同步解码");
        Check(OH_AVFormat_SetIntValue(trackFormat, OH_MD_KEY_AUDIO_SAMPLE_FORMAT, SAMPLE_S16LE), "无法指定 PCM 格式");
        Check(OH_AudioCodec_Configure(codec, trackFormat) == AV_ERR_OK, "音频解码配置失败");
        Check(OH_AudioCodec_Prepare(codec) == AV_ERR_OK && OH_AudioCodec_Start(codec) == AV_ERR_OK,
            "音频解码器启动失败");
    }
    void Feed()
    {
        if (inputFinished) { return; }
        uint32_t index = 0;
        const auto result = OH_AudioCodec_QueryInputBuffer(codec, &index, 0);
        if (result == AV_ERR_TRY_AGAIN_LATER) { return; }
        Check(result == AV_ERR_OK, "音频解码输入异常");
        auto buffer = OH_AudioCodec_GetInputBuffer(codec, index);
        Check(buffer && OH_AVDemuxer_ReadSampleBuffer(demuxer, track, buffer) == AV_ERR_OK,
            "读取压缩音频失败");
        OH_AVCodecBufferAttr attr {};
        Check(OH_AVBuffer_GetBufferAttr(buffer, &attr) == AV_ERR_OK, "无法读取音频帧信息");
        inputFinished = (attr.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0;
        Check(OH_AudioCodec_PushInputBuffer(codec, index) == AV_ERR_OK, "提交音频帧失败");
    }
    void OutputFormat()
    {
        auto format = OH_AudioCodec_GetOutputDescription(codec);
        Check(format, "无法获取解码后的音频格式");
        int actualRate = rate;
        int actualChannels = channels;
        int sampleFormat = SAMPLE_S16LE;
        OH_AVFormat_GetIntValue(format, OH_MD_KEY_AUD_SAMPLE_RATE, &actualRate);
        OH_AVFormat_GetIntValue(format, OH_MD_KEY_AUD_CHANNEL_COUNT, &actualChannels);
        OH_AVFormat_GetIntValue(format, OH_MD_KEY_AUDIO_SAMPLE_FORMAT, &sampleFormat);
        OH_AVFormat_Destroy(format);
        Check(sampleFormat == SAMPLE_S16LE && rate == actualRate && channels == actualChannels,
            "解码器输出的 PCM 格式发生变化，请使用普通播放");
    }
    bool Next()
    {
        if (outputFinished) { return false; }
        const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(20);
        while (!outputFinished) {
            job.CheckCancelled();
            Check(std::chrono::steady_clock::now() < deadline, "音频解码超时");
            Feed();
            uint32_t index = 0;
            auto result = OH_AudioCodec_QueryOutputBuffer(codec, &index, 10000);
            if (result == AV_ERR_TRY_AGAIN_LATER) { continue; }
            if (result == AV_ERR_STREAM_CHANGED) { OutputFormat(); continue; }
            Check(result == AV_ERR_OK, "音频解码输出异常");
            auto buffer = OH_AudioCodec_GetOutputBuffer(codec, index);
            OH_AVCodecBufferAttr attr {};
            Check(buffer && OH_AVBuffer_GetBufferAttr(buffer, &attr) == AV_ERR_OK, "无法读取 PCM 数据");
            const auto capacity = OH_AVBuffer_GetCapacity(buffer);
            Check(attr.offset >= 0 && attr.size >= 0 && attr.offset <= capacity && attr.size <= capacity - attr.offset,
                "解码输出缓冲区无效");
            outputFinished = (attr.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0;
            auto address = OH_AVBuffer_GetAddr(buffer);
            if (attr.size > 0) {
                Check(address, "PCM 地址为空");
                pcm.assign(address + attr.offset, address + attr.offset + attr.size);
                pcmOffset = 0;
            }
            Check(OH_AudioCodec_FreeOutputBuffer(codec, index) == AV_ERR_OK, "释放 PCM 帧失败");
            if (attr.size > 0) { return true; }
        }
        return false;
    }
    int Read(void *target, int length, bool *finished)
    {
        int copied = 0;
        while (copied < length) {
            job.CheckCancelled();
            if (pcmOffset >= pcm.size() && !Next()) { break; }
            const int count = static_cast<int>(std::min(static_cast<size_t>(length - copied), pcm.size() - pcmOffset));
            std::memcpy(static_cast<uint8_t *>(target) + copied, pcm.data() + pcmOffset, count);
            pcmOffset += count;
            copied += count;
        }
        *finished = outputFinished && pcmOffset >= pcm.size();
        return copied;
    }
};
struct Input {
    Decoder &decoder;
    float gain = 1;
    int delayBytes = 0;
    std::string error;
    static int32_t Request(OH_AudioNode *, void *user, void *data, int32_t size, bool *finished)
    {
        auto &input = *static_cast<Input *>(user);
        try {
            int prefix = std::min(size, input.delayBytes);
            std::memset(data, 0, prefix);
            input.delayBytes -= prefix;
            int read = prefix;
            if (read < size) { read += input.decoder.Read(static_cast<uint8_t *>(data) + prefix, size - prefix, finished); }
            else { *finished = false; }
            auto samples = static_cast<int16_t *>(data);
            for (int i = 0; i < read / 2; ++i) {
                samples[i] = static_cast<int16_t>(std::round(samples[i] * input.gain));
            }
            return read;
        } catch (const std::exception &error) {
            input.error = error.what();
            *finished = true;
            return 0;
        }
    }
};
class Pipeline {
public:
    OH_AudioSuiteEngine *engine = nullptr;
    OH_AudioSuitePipeline *pipeline = nullptr;
    OH_AudioNodeBuilder *builder = nullptr;
    std::vector<OH_AudioNode *> nodes;
    bool started = false;
    ~Pipeline()
    {
        if (started) { OH_AudioSuiteEngine_StopPipeline(pipeline); }
        for (auto it = nodes.rbegin(); it != nodes.rend(); ++it) { OH_AudioSuiteEngine_DestroyNode(*it); }
        if (builder) { OH_AudioSuiteNodeBuilder_Destroy(builder); }
        if (pipeline) { OH_AudioSuiteEngine_DestroyPipeline(pipeline); }
        if (engine) { OH_AudioSuiteEngine_Destroy(engine); }
    }
    void Create()
    {
        Suite(OH_AudioSuiteEngine_Create(&engine), "当前设备无法创建音效引擎");
        // The realtime mode only permits EQ. EDIT mode is required for the
        // complete catalogue and runs off the playback/UI threads.
        Suite(OH_AudioSuiteEngine_CreatePipeline(engine, &pipeline, AUDIOSUITE_PIPELINE_EDIT_MODE), "创建音效处理链失败");
        Suite(OH_AudioSuiteNodeBuilder_Create(&builder), "创建音效节点构建器失败");
    }
    OH_AudioNode *Node(OH_AudioNode_Type type, const OH_AudioFormat *format = nullptr, Input *input = nullptr)
    {
        Suite(OH_AudioSuiteNodeBuilder_Reset(builder), "重置音效构建器失败");
        Suite(OH_AudioSuiteNodeBuilder_SetNodeType(builder, type), "设置音效节点失败");
        if (format) { Suite(OH_AudioSuiteNodeBuilder_SetFormat(builder, *format), "设置音效 PCM 格式失败"); }
        if (input) { Suite(OH_AudioSuiteNodeBuilder_SetRequestDataCallback(builder, Input::Request, input), "设置音效输入失败"); }
        OH_AudioNode *node = nullptr;
        Suite(OH_AudioSuiteEngine_CreateNode(pipeline, builder, &node), "当前设备不支持所选音效");
        nodes.push_back(node);
        return node;
    }
    void Configure(OH_AudioNode *effect, const Config &config)
    {
        switch (config.type) {
            case 201: Suite(OH_AudioSuiteEngine_SetEqualizerFrequencyBandGains(effect, config.gains), "设置均衡器失败"); break;
            case 203: Suite(OH_AudioSuiteEngine_SetSoundFieldType(effect, static_cast<OH_SoundFieldType>(config.variant)), "设置声场失败"); break;
            case 205: Suite(OH_AudioSuiteEngine_SetVoiceBeautifierType(effect, static_cast<OH_VoiceBeautifierType>(config.variant)), "设置人声美化失败"); break;
            case 206: Suite(OH_AudioSuiteEngine_SetEnvironmentType(effect, static_cast<OH_EnvironmentType>(config.variant)), "设置环境效果失败"); break;
            case 208: {
                if (config.variant == 1) {
                    OH_AudioSuite_SpaceRenderRotationParams params {config.x, config.y, config.z, config.rotationTime, static_cast<OH_AudioSuite_SurroundDirection>(config.direction)};
                    Suite(OH_AudioSuiteEngine_SetSpaceRenderRotationParams(effect, params), "设置空间环绕失败");
                } else if (config.variant == 2) {
                    OH_AudioSuite_SpaceRenderExtensionParams params {config.radius, config.angle};
                    Suite(OH_AudioSuiteEngine_SetSpaceRenderExtensionParams(effect, params), "设置空间扩展失败");
                } else {
                    OH_AudioSuite_SpaceRenderPositionParams params {config.x, config.y, config.z};
                    Suite(OH_AudioSuiteEngine_SetSpaceRenderPositionParams(effect, params), "设置空间位置失败");
                }
                break;
            }
            case 209: {
                OH_AudioSuite_PureVoiceChangeOption params {static_cast<OH_AudioSuite_PureVoiceChangeGenderOption>(config.gender),
                    static_cast<OH_AudioSuite_PureVoiceChangeType>(config.variant), config.voicePitch};
                Suite(OH_AudioSuiteEngine_SetPureVoiceChangeOption(effect, params), "设置纯人声变声失败");
                break;
            }
            case 210: Suite(OH_AudioSuiteEngine_SetGeneralVoiceChangeType(effect, static_cast<OH_AudioSuite_GeneralVoiceChangeType>(config.variant)), "设置通用变声失败"); break;
            case 211: Suite(OH_AudioSuiteEngine_SetTempoAndPitch(effect, config.tempo, config.pitch), "设置音调与节奏失败"); break;
            default: break;
        }
    }
};
OH_AudioFormat Format(int rate, int channels, OH_Audio_SampleFormat sample = AUDIO_SAMPLE_S16LE)
{
    return {static_cast<OH_Audio_SampleRate>(rate), channels == 1 ? CH_LAYOUT_MONO : CH_LAYOUT_STEREO,
        static_cast<uint32_t>(channels), AUDIO_ENCODING_TYPE_RAW, sample};
}
void WriteAll(int fd, const void *data, size_t length)
{
    const auto bytes = static_cast<const uint8_t *>(data);
    size_t written = 0;
    while (written < length) {
        const auto count = write(fd, bytes + written, length - written);
        Check(count > 0, "写入音效缓存失败，存储空间可能不足");
        written += static_cast<size_t>(count);
    }
}
void WaveHeader(int fd, uint32_t size)
{
    std::array<uint8_t, 44> header {};
    auto put16 = [&](size_t pos, uint16_t value) { header[pos] = value & 255; header[pos + 1] = value >> 8; };
    auto put32 = [&](size_t pos, uint32_t value) {
        for (int byte = 0; byte < 4; ++byte) { header[pos + byte] = (value >> (byte * 8)) & 255; }
    };
    std::memcpy(header.data(), "RIFF", 4); put32(4, size + 36);
    std::memcpy(header.data() + 8, "WAVEfmt ", 8); put32(16, 16); put16(20, 1);
    put16(22, OUTPUT_CHANNELS); put32(24, OUTPUT_RATE); put32(28, OUTPUT_RATE * OUTPUT_CHANNELS * 2);
    put16(32, OUTPUT_CHANNELS * 2); put16(34, 16);
    std::memcpy(header.data() + 36, "data", 4); put32(40, size);
    Check(lseek(fd, 0, SEEK_SET) >= 0, "无法写入 WAV 文件头");
    WriteAll(fd, header.data(), header.size());
}
void Process(Job &job)
{
    std::unique_lock<std::mutex> renderLock(renderMutex);
    job.CheckCancelled();
    bool supported = false;
    Suite(OH_AudioSuiteEngine_IsNodeTypeSupported(static_cast<OH_AudioNode_Type>(job.config.type), &supported), "无法查询音效能力");
    Check(supported, "当前设备不支持所选音效");
    Decoder decoder(job);
    decoder.Open();
    Input first {decoder};
    std::unique_ptr<Job> mixingJob;
    std::unique_ptr<Decoder> duplicate;
    std::unique_ptr<Input> second;
    Pipeline graph;
    graph.Create();
    const auto inputFormat = Format(decoder.rate, decoder.channels);
    const auto outputFormat = Format(OUTPUT_RATE, OUTPUT_CHANNELS);
    const auto splitFormat = Format(OUTPUT_RATE, OUTPUT_CHANNELS, AUDIO_SAMPLE_F32LE);
    auto input = graph.Node(INPUT_NODE_TYPE_DEFAULT, &inputFormat, &first);
    auto effect = graph.Node(static_cast<OH_AudioNode_Type>(job.config.type));
    graph.Configure(effect, job.config);
    Suite(OH_AudioSuiteEngine_ConnectNodes(input, effect), "连接音效输入失败");
    if (job.config.type == 207) {
        if (!job.config.mixUri.empty()) {
            mixingJob = std::make_unique<Job>();
            mixingJob->cancelled = job.cancelled;
            mixingJob->inputFd = open(job.config.mixUri.c_str(), O_RDONLY);
            Check(mixingJob->inputFd >= 0, "混音的第二段音频已失效，请重新选择");
            duplicate = std::make_unique<Decoder>(*mixingJob);
        } else {
            duplicate = std::make_unique<Decoder>(job);
        }
        duplicate->Open();
        second = std::make_unique<Input>(Input {*duplicate});
        first.gain = job.config.vocalMix;
        second->gain = 1 - job.config.vocalMix;
        if (!mixingJob) { second->delayBytes = decoder.rate * decoder.channels * 2 * 80 / 1000; }
        const auto secondFormat = Format(duplicate->rate, duplicate->channels);
        auto otherInput = graph.Node(INPUT_NODE_TYPE_DEFAULT, &secondFormat, second.get());
        Suite(OH_AudioSuiteEngine_ConnectNodes(otherInput, effect), "连接混音的第二路输入失败");
    }
    const bool separation = job.config.type == 204;
    auto output = graph.Node(OUTPUT_NODE_TYPE_DEFAULT, separation ? &splitFormat : &outputFormat);
    Suite(OH_AudioSuiteEngine_ConnectNodes(effect, output), "连接音效输出失败");
    if (separation) {
        auto accompaniment = graph.Node(OUTPUT_NODE_TYPE_DEFAULT, &splitFormat);
        Suite(OH_AudioSuiteEngine_ConnectNodes(effect, accompaniment), "连接伴奏输出失败");
    }
    Suite(OH_AudioSuiteEngine_StartPipeline(graph.pipeline), "启动音效处理失败");
    graph.started = true;
    int fd = open(job.output.c_str(), O_CREAT | O_EXCL | O_RDWR, 0600);
    Check(fd >= 0, "无法创建音效缓存");
    job.outputCreated = true;
    try {
        WaveHeader(fd, 0);
        uint32_t total = 0;
        bool finished = false;
        int stalled = 0;
        std::array<int16_t, 4096> pcm {};
        std::array<float, 4096> vocals {};
        std::array<float, 4096> backing {};
        const auto deadline = std::chrono::steady_clock::now() + std::chrono::minutes(5);
        while (!finished) {
            job.CheckCancelled();
            Check(std::chrono::steady_clock::now() < deadline, "音效处理超过 5 分钟，请关闭音效或更换效果");
            int response = 0;
            if (separation) {
                void *buffers[] {vocals.data(), backing.data()};
                OH_AudioDataArray data {buffers, 2, static_cast<int32_t>(sizeof(vocals))};
                Suite(OH_AudioSuiteEngine_MultiRenderFrame(graph.pipeline, &data, &response, &finished), "音源分离处理失败");
                Check(response >= 0 && response <= static_cast<int>(sizeof(vocals)) && response % 8 == 0,
                    "音源分离返回的帧长度无效");
                const int samples = response / sizeof(float);
                for (int i = 0; i < samples; ++i) {
                    // 100% keeps the original vocals + accompaniment. The slider
                    // attenuates vocals while preserving accompaniment.
                    const float sample = std::clamp(vocals[i] * job.config.vocalMix + backing[i], -1.0f, 1.0f);
                    pcm[i] = static_cast<int16_t>(std::round(sample * 32767));
                }
                response = samples * sizeof(int16_t);
            } else {
                Suite(OH_AudioSuiteEngine_RenderFrame(graph.pipeline, pcm.data(), sizeof(pcm), &response, &finished), "音效渲染失败");
                Check(response >= 0 && response <= static_cast<int>(sizeof(pcm)) && response % 4 == 0,
                    "音效返回的帧长度无效");
            }
            Check(first.error.empty(), first.error.c_str());
            if (second) { Check(second->error.empty(), second->error.c_str()); }
            if (response == 0 && !finished) {
                Check(++stalled < 1000, "音效处理没有输出，请使用普通播放");
                std::this_thread::sleep_for(std::chrono::milliseconds(2));
            } else { stalled = 0; }
            Check(static_cast<size_t>(total) + response < MAX_CACHE_BYTES - 44, "音效缓存超过 256 MB 上限");
            WriteAll(fd, pcm.data(), static_cast<size_t>(response));
            total += response;
        }
        Check(total > 0, "所选音效没有生成音频");
        WaveHeader(fd, total);
        Check(fsync(fd) == 0, "音效缓存保存失败");
        close(fd);
    } catch (...) {
        close(fd);
        unlink(job.output.c_str());
        throw;
    }
}
napi_value Undefined(napi_env env)
{
    napi_value result; napi_get_undefined(env, &result); return result;
}
double Number(napi_env env, napi_value value)
{
    double result = 0;
    Check(napi_get_value_double(env, value, &result) == napi_ok && std::isfinite(result), "音效参数必须是有限数字");
    return result;
}
double Property(napi_env env, napi_value object, const char *name)
{
    napi_value value;
    Check(napi_get_named_property(env, object, name, &value) == napi_ok, "缺少音效参数");
    return Number(env, value);
}
std::string String(napi_env env, napi_value value)
{
    size_t size = 0;
    Check(napi_get_value_string_utf8(env, value, nullptr, 0, &size) == napi_ok && size < 8192, "音频地址无效");
    std::vector<char> bytes(size + 1);
    Check(napi_get_value_string_utf8(env, value, bytes.data(), bytes.size(), &size) == napi_ok, "音频地址无效");
    return std::string(bytes.data(), size);
}
void Execute(napi_env, void *data)
{
    auto &job = *static_cast<Job *>(data);
    try { Process(job); }
    catch (const std::exception &error) { job.error = error.what(); }
    catch (...) { job.error = "音效处理发生未知错误"; }
}
void Complete(napi_env env, napi_status status, void *data)
{
    std::unique_ptr<Job> job(static_cast<Job *>(data));
    if (status != napi_ok && job->error.empty()) { job->error = "音效任务已取消"; }
    if (job->cancelled->load() && job->error.empty()) { job->error = "音效处理已取消"; }
    if (!job->error.empty()) {
        if (job->outputCreated) { unlink(job->output.c_str()); }
        napi_value message, error;
        napi_create_string_utf8(env, job->error.c_str(), NAPI_AUTO_LENGTH, &message);
        napi_create_error(env, nullptr, message, &error);
        napi_reject_deferred(env, job->deferred, error);
    } else {
        napi_value path;
        napi_create_string_utf8(env, job->output.c_str(), NAPI_AUTO_LENGTH, &path);
        napi_resolve_deferred(env, job->deferred, path);
    }
    {
        std::lock_guard<std::mutex> lock(jobsMutex);
        cancellations.erase(job->id);
    }
    napi_delete_async_work(env, job->work);
    job->work = nullptr;
}
napi_value Prepare(napi_env env, napi_callback_info info)
{
    try {
        size_t count = 6;
        napi_value args[6];
        napi_get_cb_info(env, info, &count, args, nullptr, nullptr);
        Check(count == 6, "音效任务参数数量错误");
        auto job = std::make_unique<Job>();
        job->ownerEnv = env;
        job->id = static_cast<int>(Number(env, args[0]));
        job->uri = String(env, args[1]);
        const int sourceFd = static_cast<int>(Number(env, args[2]));
        if (sourceFd >= 0) { job->inputFd = dup(sourceFd); Check(job->inputFd >= 0, "音频句柄已失效"); }
        job->inputLength = static_cast<int64_t>(Number(env, args[3]));
        job->output = String(env, args[4]);
        Check(job->output.size() > 0 && job->output.front() == '/', "音效缓存必须使用应用内部绝对路径");
        auto &config = job->config;
        config.type = static_cast<int>(Property(env, args[5], "nodeType"));
        config.variant = static_cast<int>(Property(env, args[5], "variant"));
        Check(config.type >= 201 && config.type <= 211, "未知音效类型");
        config.vocalMix = static_cast<float>(std::clamp(Property(env, args[5], "vocalMix"), 0.0, 1.0));
        config.pitch = static_cast<float>(std::clamp(Property(env, args[5], "pitch"), 0.1, 5.0));
        config.tempo = static_cast<float>(std::clamp(Property(env, args[5], "tempo"), 0.5, 10.0));
        config.x = static_cast<float>(std::clamp(Property(env, args[5], "x"), -5.0, 5.0));
        config.y = static_cast<float>(std::clamp(Property(env, args[5], "y"), -5.0, 5.0));
        config.z = static_cast<float>(std::clamp(Property(env, args[5], "z"), -5.0, 5.0));
        config.radius = static_cast<float>(std::clamp(Property(env, args[5], "radius"), 1.0, 5.0));
        config.angle = static_cast<int>(std::clamp(Property(env, args[5], "angle"), 1.0, 359.0));
        config.rotationTime = static_cast<int>(std::clamp(Property(env, args[5], "rotationTime"), 2.0, 40.0));
        config.gender = static_cast<int>(std::clamp(Property(env, args[5], "gender"), 1.0, 2.0));
        config.direction = static_cast<int>(std::clamp(Property(env, args[5], "direction"), 0.0, 1.0));
        const double voicePitch = Property(env, args[5], "voicePitch");
        config.voicePitch = voicePitch == 0 ? 0 : static_cast<float>(std::clamp(voicePitch, 0.3, 3.0));
        napi_value mixing;
        Check(napi_get_named_property(env, args[5], "mixUri", &mixing) == napi_ok, "缺少混音配置");
        config.mixUri = String(env, mixing);
        Check(config.mixUri.empty() || config.mixUri.front() == '/', "第二路混音必须使用已导入的音频");
        napi_value gains;
        napi_get_named_property(env, args[5], "gains", &gains);
        uint32_t length = 0;
        Check(napi_get_array_length(env, gains, &length) == napi_ok && length == EQUALIZER_BAND_NUM, "均衡器必须提供 10 个频段");
        for (uint32_t band = 0; band < length; ++band) {
            napi_value value; napi_get_element(env, gains, band, &value);
            config.gains.gains[band] = static_cast<int>(std::round(std::clamp(Number(env, value), -12.0, 12.0)));
        }
        napi_value promise, name;
        Check(napi_create_promise(env, &job->deferred, &promise) == napi_ok, "无法创建音效任务");
        napi_create_string_utf8(env, "MusicAudioSuite", NAPI_AUTO_LENGTH, &name);
        Check(napi_create_async_work(env, nullptr, name, Execute, Complete, job.get(), &job->work) == napi_ok, "无法创建音效线程任务");
        {
            std::lock_guard<std::mutex> lock(jobsMutex);
            Check(cancellations.count(job->id) == 0, "音效任务重复");
            cancellations[job->id] = job->cancelled;
        }
        Check(napi_queue_async_work(env, job->work) == napi_ok, "无法启动音效线程任务");
        job.release();
        return promise;
    } catch (const std::exception &error) {
        napi_throw_error(env, nullptr, error.what());
        return Undefined(env);
    }
}
napi_value Cancel(napi_env env, napi_callback_info info)
{
    size_t count = 1; napi_value argument;
    napi_get_cb_info(env, info, &count, &argument, nullptr, nullptr);
    int32_t id = 0;
    if (count && napi_get_value_int32(env, argument, &id) == napi_ok) {
        std::lock_guard<std::mutex> lock(jobsMutex);
        auto found = cancellations.find(id);
        if (found != cancellations.end()) { found->second->store(true); }
    }
    return Undefined(env);
}
napi_value Supported(napi_env env, napi_callback_info)
{
    napi_value result;
    napi_create_array(env, &result);
    uint32_t index = 0;
    for (int type = 201; type <= 211; ++type) {
        bool supported = false;
        if (OH_AudioSuiteEngine_IsNodeTypeSupported(static_cast<OH_AudioNode_Type>(type), &supported) == AUDIOSUITE_SUCCESS && supported) {
            napi_value number; napi_create_int32(env, type, &number);
            napi_set_element(env, result, index++, number);
        }
    }
    return result;
}
napi_value Init(napi_env env, napi_value exports)
{
    napi_property_descriptor properties[] {
        {"process", nullptr, Prepare, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"cancel", nullptr, Cancel, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"supportedNodes", nullptr, Supported, nullptr, nullptr, nullptr, napi_default, nullptr}
    };
    napi_define_properties(env, exports, sizeof(properties) / sizeof(properties[0]), properties);
    return exports;
}
napi_module module {1, 0, nullptr, Init, "music_effects", nullptr, {0}};
}
extern "C" __attribute__((constructor)) void RegisterMusicEffects()
{
    napi_module_register(&module);
}
