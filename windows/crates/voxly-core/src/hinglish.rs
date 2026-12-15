use std::collections::HashMap;

fn common_hinglish_word(word: &str) -> Option<&'static str> {
    match word {
        "मैं" => Some("main"),
        "में" => Some("mein"),
        "है" => Some("hai"),
        "हैं" => Some("hain"),
        "हूँ" | "हूं" => Some("hoon"),
        "हो" => Some("ho"),
        "था" => Some("tha"),
        "थे" => Some("the"),
        "थी" => Some("thi"),
        "नहीं" | "नही" => Some("nahi"),
        "ना" | "न" => Some("na"),
        "क्या" => Some("kya"),
        "क्यों" => Some("kyon"),
        "क्योंकि" => Some("kyunki"),
        "कैसे" => Some("kaise"),
        "कौन" => Some("kaun"),
        "कहाँ" | "कहां" => Some("kahan"),
        "यहाँ" | "यहां" => Some("yahan"),
        "वहाँ" | "वहां" => Some("wahan"),
        "जहाँ" | "जहां" => Some("jahan"),
        "वह" | "वो" | "वे" => Some("wo"),
        "यह" | "ये" => Some("ye"),
        "अभी" => Some("abhi"),
        "तभी" => Some("tabhi"),
        "कभी" => Some("kabhi"),
        "सभी" => Some("sabhi"),
        "सब" => Some("sab"),
        "कुछ" => Some("kuch"),
        "बहुत" => Some("bahut"),
        "ज़्यादा" | "ज्यादा" => Some("zyada"),
        "अच्छा" => Some("achha"),
        "अच्छे" => Some("achhe"),
        "अच्छी" => Some("achhi"),
        "ठीक" => Some("theek"),
        "भाई" => Some("bhai"),
        "यार" => Some("yaar"),
        "दोस्त" => Some("dost"),
        "और" => Some("aur"),
        "या" => Some("ya"),
        "तो" => Some("to"),
        "भी" => Some("bhi"),
        "ही" => Some("hi"),
        "अगर" => Some("agar"),
        "मगर" => Some("magar"),
        "लेकिन" => Some("lekin"),
        "पर" => Some("par"),
        "कि" => Some("ki"),
        "का" => Some("ka"),
        "की" => Some("ki"),
        "के" => Some("ke"),
        "को" => Some("ko"),
        "से" => Some("se"),
        "ने" => Some("ne"),
        "कर" => Some("kar"),
        "करो" => Some("karo"),
        "करना" => Some("karna"),
        "करनी" => Some("karni"),
        "करने" => Some("karne"),
        "किया" => Some("kiya"),
        "दिया" => Some("diya"),
        "लिया" => Some("liya"),
        "होगा" => Some("hoga"),
        "होगी" => Some("hogi"),
        "होंगे" => Some("honge"),
        "रहा" => Some("raha"),
        "रही" => Some("rahi"),
        "रहे" => Some("rahe"),
        "वाला" => Some("wala"),
        "वाली" => Some("wali"),
        "वाले" => Some("wale"),
        "मुझे" => Some("mujhe"),
        "तुझे" => Some("tujhe"),
        "उसे" => Some("use"),
        "हमें" => Some("hamein"),
        "तुम्हें" => Some("tumhein"),
        "मेरा" => Some("mera"),
        "मेरी" => Some("meri"),
        "मेरे" => Some("mere"),
        "तेरा" => Some("tera"),
        "तेरी" => Some("teri"),
        "तेरे" => Some("tere"),
        "हमारा" => Some("hamara"),
        "तुम्हारा" => Some("tumhara"),
        "अपना" => Some("apna"),
        "अपनी" => Some("apni"),
        "अपने" => Some("apne"),
        "साथ" => Some("saath"),
        "पास" => Some("paas"),
        "बाद" => Some("baad"),
        "पहले" => Some("pehle"),
        "काम" => Some("kaam"),
        "नाम" => Some("naam"),
        "बात" => Some("baat"),
        "समय" => Some("samay"),
        "आज" => Some("aaj"),
        "कल" => Some("kal"),
        "समझ" => Some("samajh"),
        "बोल" => Some("bol"),
        "बोलो" => Some("bolo"),
        "लिख" => Some("likh"),
        "लिखो" => Some("likho"),
        "देख" => Some("dekh"),
        "देखो" => Some("dekho"),
        "सुन" => Some("sun"),
        "सुनो" => Some("suno"),
        "सिर्फ" => Some("sirf"),
        "बस" => Some("bas"),
        "पता" => Some("pata"),
        "चाहिए" => Some("chahiye"),
        "सकता" => Some("sakta"),
        "सकती" => Some("sakti"),
        "सकते" => Some("sakte"),
        "जाएगा" => Some("jayega"),
        "पड़ेगा" => Some("padega"),
        "होता" => Some("hota"),
        "होती" => Some("hoti"),
        "होते" => Some("hote"),
        "गया" => Some("gaya"),
        "गई" => Some("gayi"),
        "गए" => Some("gaye"),
        "आया" => Some("aaya"),
        "आए" => Some("aaye"),
        "आई" => Some("aayi"),
        "हुआ" => Some("hua"),
        "हुई" => Some("hui"),
        "हुए" => Some("hue"),
        "हिंदी" | "हिन्दी" => Some("hindi"),
        "चाहता" => Some("chahta"),
        "चाहती" => Some("chahti"),
        "चाहते" => Some("chahte"),
        "सही" => Some("sahi"),
        "दो" => Some("do"),
        "देना" => Some("dena"),
        "लेना" => Some("lena"),
        "जाना" => Some("jana"),
        "आना" => Some("aana"),
        "प्लीज" => Some("please"),
        "फिक्स" => Some("fix"),
        "कोड" => Some("code"),
        "बग" => Some("bug"),
        "प्रॉम्प्ट" => Some("prompt"),
        "टेस्ट" => Some("test"),
        "ऐप" => Some("app"),
        "फाइल" => Some("file"),
        "बटन" => Some("button"),
        "साउंड" => Some("sound"),
        "चैटजीपीटी" => Some("ChatGPT"),
        "क्लॉड" => Some("Claude"),
        "लॉगिन" => Some("login"),
        "साइनअप" => Some("signup"),
        "सेंड" => Some("send"),
        "पेस्ट" => Some("paste"),
        "डिलीट" => Some("delete"),
        "कॉपी" => Some("copy"),
        "एंटर" => Some("enter"),
        "शॉर्टकट" => Some("shortcut"),
        "रिकॉर्ड" => Some("record"),
        "रिकॉर्डिंग" => Some("recording"),
        "हेल्लो" | "हेलो" => Some("hello"),
        "ओके" => Some("okay"),
        "सॉरी" => Some("sorry"),
        "मैसेज" => Some("message"),
        "ईमेल" => Some("email"),
        "मीटिंग" => Some("meeting"),
        "प्रोजेक्ट" => Some("project"),
        "सर्वर" => Some("server"),
        "डेटाबेस" => Some("database"),
        "द" => Some("the"),
        "इन" => Some("in"),
        "एंड" => Some("and"),
        "डोमेन" => Some("domain"),
        "सबडोमेन" => Some("subdomain"),
        "होस्टिंग" => Some("hosting"),
        "सीक्रेट" => Some("secret"),
        "सीक्रेट्स" => Some("secrets"),
        "ऑप्शन" => Some("option"),
        "ऑप्शंस" => Some("options"),
        "प्रॉब्लम" => Some("problem"),
        "सिस्टम" => Some("system"),
        "मॉडल" => Some("model"),
        "इंस्टॉल" => Some("install"),
        "अकाउंट" => Some("account"),
        "पासवर्ड" => Some("password"),
        "वेबसाइट" => Some("website"),
        "ब्राउज़र" => Some("browser"),
        "टर्मिनल" => Some("terminal"),
        "एडमिन" => Some("admin"),
        "यूजर" => Some("user"),
        "एपीआई" => Some("API"),
        "डेटा" => Some("data"),
        "मतलब" => Some("matlab"),
        "तरीका" => Some("tareeka"),
        "आसान" => Some("aasan"),
        "पूछना" => Some("poochhna"),
        _ => None,
    }
}

fn is_devanagari(c: char) -> bool {
    let v = c as u32;
    (0x0900..=0x097F).contains(&v)
}

fn is_devanagari_word_char(c: char) -> bool {
    let v = c as u32;
    is_devanagari(c) && v != 0x0964 && v != 0x0965 && !(0x0966..=0x096F).contains(&v)
}

fn independent_vowel(v: u32) -> Option<&'static str> {
    match v {
        0x0905 => Some("a"),
        0x0906 => Some("aa"),
        0x0907 => Some("i"),
        0x0908 => Some("ee"),
        0x0909 => Some("u"),
        0x090A => Some("oo"),
        0x090B => Some("ri"),
        0x090F | 0x090D => Some("e"),
        0x0910 => Some("ai"),
        0x0913 | 0x0911 => Some("o"),
        0x0914 => Some("au"),
        _ => None,
    }
}

fn matra_str(v: u32) -> Option<&'static str> {
    match v {
        0x093E => Some("aa"),
        0x093F => Some("i"),
        0x0940 => Some("ee"),
        0x0941 => Some("u"),
        0x0942 => Some("oo"),
        0x0943 => Some("ri"),
        0x0947 | 0x0945 => Some("e"),
        0x0948 => Some("ai"),
        0x094B | 0x0949 => Some("o"),
        0x094C => Some("au"),
        _ => None,
    }
}

fn consonant_str(v: u32) -> Option<&'static str> {
    match v {
        0x0915 => Some("k"),
        0x0916 => Some("kh"),
        0x0917 => Some("g"),
        0x0918 => Some("gh"),
        0x0919 => Some("ng"),
        0x091A => Some("ch"),
        0x091B => Some("chh"),
        0x091C => Some("j"),
        0x091D => Some("jh"),
        0x091E => Some("ny"),
        0x091F => Some("t"),
        0x0920 => Some("th"),
        0x0921 => Some("d"),
        0x0922 => Some("dh"),
        0x0923 => Some("n"),
        0x0924 => Some("t"),
        0x0925 => Some("th"),
        0x0926 => Some("d"),
        0x0927 => Some("dh"),
        0x0928 => Some("n"),
        0x092A => Some("p"),
        0x092B => Some("ph"),
        0x092C => Some("b"),
        0x092D => Some("bh"),
        0x092E => Some("m"),
        0x092F => Some("y"),
        0x0930 => Some("r"),
        0x0932 => Some("l"),
        0x0935 => Some("v"),
        0x0936 | 0x0937 => Some("sh"),
        0x0938 => Some("s"),
        0x0939 => Some("h"),
        0x0958 => Some("q"),
        0x0959 => Some("kh"),
        0x095A => Some("gh"),
        0x095B => Some("z"),
        0x095C => Some("d"),
        0x095D => Some("dh"),
        0x095E => Some("f"),
        0x095F => Some("y"),
        _ => None,
    }
}

fn nukta_base(v: u32) -> Option<&'static str> {
    match v {
        0x0915 => Some("q"),
        0x0916 => Some("kh"),
        0x0917 => Some("gh"),
        0x091C => Some("z"),
        0x0921 => Some("d"),
        0x0922 => Some("dh"),
        0x092B => Some("f"),
        _ => None,
    }
}

fn adjust_word_end_matra(matra: &str, at_word_end: bool) -> &str {
    if !at_word_end {
        return matra;
    }
    match matra {
        "aa" => "a",
        "ee" => "i",
        "oo" => "u",
        other => other,
    }
}

fn should_insert_inherent_schwa(chars: &[u32], next_index: usize) -> bool {
    if next_index >= chars.len() {
        return false;
    }
    let remaining = chars.len() - next_index;
    if remaining == 1 && consonant_str(chars[next_index]).is_some() {
        return true;
    }
    if next_index > 1
        && next_index + 1 < chars.len()
        && consonant_str(chars[next_index]).is_some()
        && matra_str(chars[next_index + 1]).is_some()
    {
        return false;
    }
    true
}

pub fn transliterate_devanagari_word(word: &str) -> String {
    if let Some(known) = common_hinglish_word(word) {
        return known.to_string();
    }

    let chars: Vec<u32> = word.chars().map(|c| c as u32).collect();
    let mut out = String::new();
    let mut i = 0;
    let count = chars.len();

    while i < count {
        let v = chars[i];

        if i + 2 < count && chars[i + 1] == 0x094D {
            let conjunct = match (chars[i], chars[i + 2]) {
                (0x0915, 0x0937) => Some("ksh"),
                (0x0924, 0x0930) => Some("tr"),
                (0x091C, 0x091E) => Some("gy"),
                _ => None,
            };
            if let Some(c) = conjunct {
                out.push_str(c);
                i += 3;
                if i < count {
                    if let Some(m) = matra_str(chars[i]) {
                        out.push_str(adjust_word_end_matra(m, i == count - 1));
                        i += 1;
                    } else if chars[i] == 0x094D {
                        i += 1;
                    } else {
                        out.push('a');
                    }
                }
                continue;
            }
        }

        if let Some(vowel) = independent_vowel(v) {
            if v == 0x0908 && i == count - 1 {
                out.push('i');
            } else {
                out.push_str(vowel);
            }
            i += 1;
            continue;
        }

        if let Some(mut base) = consonant_str(v) {
            i += 1;
            if i < count && chars[i] == 0x093C {
                if let Some(nb) = nukta_base(v) {
                    base = nb;
                }
                i += 1;
            }
            out.push_str(base);

            if i < count {
                let next = chars[i];
                if next == 0x094D {
                    i += 1;
                } else if let Some(m) = matra_str(next) {
                    let at_end = (i == count - 1)
                        || (i == count - 2 && (chars[i + 1] == 0x0902 || chars[i + 1] == 0x0901));
                    out.push_str(adjust_word_end_matra(m, at_end));
                    i += 1;
                } else if next == 0x0902 || next == 0x0901 {
                    out.push('a');
                } else if should_insert_inherent_schwa(&chars, i) {
                    out.push('a');
                }
            } else if out.len() <= 2 && count == 1 {
                out.push('a');
            }
            continue;
        }

        if v == 0x0902 || v == 0x0901 {
            let next_cons = if i + 1 < count { chars[i + 1] } else { 0 };
            let is_labial = matches!(next_cons, 0x092A | 0x092B | 0x092C | 0x092D | 0x092E);
            out.push(if is_labial { 'm' } else { 'n' });
            i += 1;
            continue;
        }

        if v == 0x0903 {
            out.push('h');
            i += 1;
            continue;
        }

        i += 1;
    }

    let _unused: HashMap<&str, &str> = HashMap::new();
    out
}

pub fn transliterate_devanagari_to_hinglish(input: &str) -> String {
    if !input.chars().any(is_devanagari) {
        return input.to_string();
    }

    let mut out = String::with_capacity(input.len());
    let mut word = String::new();

    let flush = |w: &mut String, dest: &mut String| {
        if !w.is_empty() {
            dest.push_str(&transliterate_devanagari_word(w));
            w.clear();
        }
    };

    for ch in input.chars() {
        if is_devanagari_word_char(ch) {
            word.push(ch);
        } else {
            flush(&mut word, &mut out);
            let v = ch as u32;
            if v == 0x0964 || v == 0x0965 {
                out.push('.');
            } else if (0x0966..=0x096F).contains(&v) {
                if let Some(digit) = char::from_u32(('0' as u32) + (v - 0x0966)) {
                    out.push(digit);
                }
            } else {
                out.push(ch);
            }
        }
    }
    flush(&mut word, &mut out);
    out
}
