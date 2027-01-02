import Foundation

/// How Chinese characters are typed on a Latin keyboard, so a title is found without switching input methods: "wendang",
/// "wend" and "wd" all find 文档.
enum Pinyin {
    /// A character's syllables in plain letters, without tones; none for anything but a Chinese character. Most have one;
    /// the common characters that are read differently from word to word have them all, since a title doesn't say which it is.
    static func readings(of code: UInt32) -> [[UInt32]] {
        guard isChinese(code) else { return [] }
        return cache.value(for: code) {
            guard let scalar = UnicodeScalar(code) else { return [] }
            let character = Character(scalar)
            var spelled = several[character] ?? []
            let text = NSMutableString(string: String(character))
            if CFStringTransform(text, nil, kCFStringTransformMandarinLatin, false) { spelled.insert(text as String, at: 0) }
            var result = [[UInt32]]()
            for reading in spelled {
                for letters in plain(reading) where !letters.isEmpty && !result.contains(letters) { result.append(letters) }
            }
            return result
        }
    }

    static func isChinese(_ code: UInt32) -> Bool {
        (0x4E00...0x9FFF).contains(code) || (0x3400...0x4DBF).contains(code) || code == 0x3007 || (0x20000...0x3FFFF).contains(code)
    }

    /// Kana: a title with any is Japanese, whose characters are read in another way altogether.
    static func isKana(_ code: UInt32) -> Bool {
        (0x3041...0x3096).contains(code) || (0x30A1...0x30FA).contains(code)
    }

    /// Without tone marks; "lǜ" is typed "lv" or, where ü isn't at hand, "lu". Nothing for what isn't spelled in letters.
    private static func plain(_ reading: String) -> [[UInt32]] {
        var withU = [UInt32](), withV = [UInt32]()
        for character in reading.lowercased() {
            let scalars = String(character).decomposedStringWithCanonicalMapping.unicodeScalars
            guard let base = scalars.first?.value, (0x61...0x7A).contains(base) else { return [] }
            let isUmlaut = base == 0x75 && scalars.contains { $0.value == 0x308 }
            withU.append(base)
            withV.append(isUmlaut ? 0x76 : base)
        }
        return withU == withV ? [withU] : [withV, withU]
    }

    /// Characters in everyday words that macOS gives only one reading of.
    private static let several: [Character: [String]] = {
        let table = """
        长長 chang zhang|行 hang xing|重 zhong chong|乐樂 yue le|会會 hui kuai|还還 huan hai|都 du dou|单單 dan shan|调調 diao tiao
        传傳 chuan zhuan|弹彈 dan tan|藏 cang zang|降 jiang xiang|校 xiao jiao|觉覺 jue jiao|参參 can shen|差 cha chai|曾 zeng ceng
        省 sheng xing|着 zhe zhao|著 zhu zhe|地 di de|的 de di|得 de dei|了 le liao|和 he huo|没沒 mei mo|什 shen shi|厦廈 xia sha
        朝 chao zhao|率 lü shuai|大 da dai|度 du duo|角 jiao jue|给給 gei ji|模 mo mu|种種 zhong chong|车車 che ju|系 xi ji
        薄 bao bo|便 bian pian|数數 shu shuo|卡 ka qia|仔 zi zai|折 zhe she|奇 qi ji|盛 sheng cheng|露 lu lou|血 xue xie|熟 shu shou
        剥剝 bo bao|落 luo la|秘 mi bi|番 fan pan|提 ti di|宿 su xiu|屏 ping bing|圈 quan juan|柏 bai bo|埔 bu pu|拓 tuo ta|似 si shi
        匙 chi shi|壳殼 ke qiao|勒 le lei|劲勁 jin jing|抹 mo ma|强強 qiang jiang|塞 sai se|伽 jia qie|识識 shi zhi|纤纖 xian qian
        吓嚇 xia he|削 xiao xue|谁誰 shei shui|哪 na nei|那 na nei|阿 a e|呢 ne ni|泊 bo po|炮 pao bao|说說 shuo shui|叶葉 ye xie
        乾 gan qian|区區 qu ou|解 jie xie
        """
        var readings = [Character: [String]]()
        for entry in table.split(whereSeparator: { $0 == "|" || $0.isNewline }) {
            let parts = entry.split(separator: " ").map(String.init)
            guard let characters = parts.first else { continue }
            for character in characters { readings[character] = Array(parts.dropFirst()) }
        }
        return readings
    }()

    private final class Cache {
        private let lock = NSLock()
        private var known = [UInt32: [[UInt32]]]()

        func value(for code: UInt32, _ make: () -> [[UInt32]]) -> [[UInt32]] {
            lock.lock()
            defer { lock.unlock() }
            if let value = known[code] { return value }
            let value = make()
            known[code] = value
            return value
        }
    }

    private static let cache = Cache()
}
