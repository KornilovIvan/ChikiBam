import Foundation
import Testing
@testable import ChikiBamCore

@Suite("MultipartForm")
struct MultipartFormTests {

    @Test("Поля и файл собираются с границей и CRLF")
    func buildsBody() {
        var form = MultipartForm(boundary: "BOUND")
        form.addField(name: "model", value: "whisper-large-v3")
        form.addFile(name: "file", filename: "audio.wav", contentType: "audio/wav", data: Data("RIFFxyz".utf8))

        let text = String(decoding: form.body(), as: UTF8.self)
        #expect(form.contentType == "multipart/form-data; boundary=BOUND")
        #expect(text.hasPrefix("--BOUND\r\n"))
        #expect(text.contains("Content-Disposition: form-data; name=\"model\"\r\n\r\nwhisper-large-v3\r\n"))
        #expect(text.contains("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\nRIFFxyz\r\n"))
        #expect(text.hasSuffix("--BOUND--\r\n"))
    }

    @Test("Пустая форма — только закрывающая граница")
    func emptyForm() {
        let form = MultipartForm(boundary: "B")
        #expect(String(decoding: form.body(), as: UTF8.self) == "--B--\r\n")
    }
}

@Suite("SpeechForm")
struct SpeechFormTests {

    private let groq = Endpoint(url: "https://api.groq.com/openai/v1", key: "k")
    private let deepSeek = Endpoint(url: "https://api.deepseek.com", key: "k")

    @Test("Модель: large-v3 для Groq на ru/auto, иначе из настроек")
    func modelChoice() {
        #expect(SpeechForm.model(settings: AppSettings(language: "ru"), endpoint: groq) == "whisper-large-v3")
        #expect(SpeechForm.model(settings: AppSettings(language: "auto"), endpoint: groq) == "whisper-large-v3")
        #expect(SpeechForm.model(settings: AppSettings(language: "en"), endpoint: groq) == AppSettings.defaultSTTModel)
        #expect(SpeechForm.model(settings: AppSettings(language: "hi"), endpoint: groq) == AppSettings.defaultSTTModel)
        #expect(SpeechForm.model(settings: AppSettings(language: "ru"), endpoint: deepSeek) == AppSettings.defaultSTTModel)
    }

    @Test("Язык и подсказка по языку")
    func languageFields() {
        func fields(_ language: String) -> [String: String] {
            Dictionary(uniqueKeysWithValues: SpeechForm.languageFields(settings: AppSettings(language: language)).map { ($0.name, $0.value) })
        }
        #expect(fields("en") == ["language": "en"])
        #expect(fields("ru") == ["language": "ru", "prompt": SpeechForm.russianPrompt])
        #expect(fields("hi") == ["language": "hi", "prompt": SpeechForm.hindiPrompt])
        #expect(fields("hinglish") == ["prompt": SpeechForm.hinglishHint])
        #expect(fields("auto") == ["prompt": SpeechForm.autoHint])
        #expect(fields("xx") == ["prompt": SpeechForm.autoHint])
    }

    @Test("Тело для Groq: файл + модель + язык/подсказка")
    func groqBody() {
        let wav = Wav.silent(seconds: 0.05, sampleRate: 16000)
        let form = SpeechForm.body(wav: wav, settings: AppSettings(language: "ru"), endpoint: groq, boundary: "B")
        let text = String(decoding: form.data, as: UTF8.self)
        #expect(form.contentType == "multipart/form-data; boundary=B")
        #expect(text.contains("name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav"))
        #expect(text.contains("name=\"model\"\r\n\r\nwhisper-large-v3"))
        #expect(text.contains("name=\"language\"\r\n\r\nru"))
        #expect(text.contains("name=\"prompt\"\r\n\r\n\(SpeechForm.russianPrompt)"))
        #expect(text.contains("RIFF"))
    }

    @Test("Тело для DeepSeek: только файл")
    func deepSeekBody() {
        let wav = Wav.silent(seconds: 0.05, sampleRate: 16000)
        let form = SpeechForm.body(wav: wav, settings: AppSettings(language: "ru"), endpoint: deepSeek, boundary: "B")
        let text = String(decoding: form.data, as: UTF8.self)
        #expect(text.contains("name=\"file\""))
        #expect(!text.contains("name=\"model\""))
        #expect(!text.contains("name=\"language\""))
        #expect(!text.contains("name=\"prompt\""))
    }
}
