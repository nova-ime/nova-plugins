#!/usr/bin/env python3
"""生成 plugins/english-complete/words.txt：常用英文词，一行一个，越常用越靠前。

词频来自 wordfreq（https://github.com/rspeer/wordfreq，数据 CC-BY-SA 4.0）。只在更新词表时手工运行，需要先装 wordfreq：
  uv run --with wordfreq python scripts/gen_english_words.py
"""
from pathlib import Path

from wordfreq import top_n_list, zipf_frequency

MIN_LEN = 4       # 词头至少 4 个字母；4 个字母的词自己不会被补出来，用来判断打的是不是已经是完整词
MIN_ZIPF = 3.2    # 大约一百万词里出现 1.6 次
# 词频表偏低、写代码和办公时常打的词：不看词频也收，仍按自己的词频排位置。
EXTRA = """anthropic async backend bitmap boolean changelog chatgpt codebase compiler config cron dataset debugger devops docker
dockerfile endpoint endpoints enum firmware frontend github gitlab grafana graphql homebrew hostname javascript jupyter kernel
kubectl kubernetes laravel localhost markdown middleware mongodb mysql namespace nginx nodejs numpy openai postgres
postgresql prometheus pytorch readme redis refactor regex repo runtime scala schema serverless sqlite stdout struct
substring subquery tensorflow terraform timestamp tokenizer typescript ubuntu unicode webhook webpack websocket wechat
whitespace workflow workspace""".split()
# 不主动提示粗口和色情词：以这些开头的都不收。
BLOCKED = ("fuck", "shit", "bitch", "cunt", "nigg", "fagg", "whore", "slut", "porn", "pussy", "dildo", "blowjob", "handjob",
           "bastard", "asshole", "retard", "hooker", "motherf", "bullshit", "cocks", "dicks", "penis", "vagin", "masturb",
           "orgasm", "horny", "titties", "boobs", "jizz", "wank", "twat", "hentai", "milfs", "nudes", "naked", "erotic")
# 丢了撇号的缩写（you're → youre），不是词。
CONTRACTIONS = set("""arent cant couldnt didnt doesnt dont hadnt hasnt havent isnt mustnt shouldnt wasnt werent wont wouldnt
youre youve youll youd theyre theyve theyll theyd weve whats thats theres heres wheres whos hows lets itll aint yall""".split())


def main():
    words = {w for w in top_n_list("en", 60000, "best") if zipf_frequency(w, "en") >= MIN_ZIPF} | set(EXTRA)
    words = [w for w in words if len(w) >= MIN_LEN and w.isascii() and w.isalpha() and w not in CONTRACTIONS
             and not w.startswith(BLOCKED)]
    words.sort(key=lambda w: (-zipf_frequency(w, "en"), w))
    out = Path(__file__).resolve().parent.parent / "plugins/english-complete/words.txt"
    out.write_text("\n".join(words) + "\n", encoding="utf-8")
    print(f"{len(words)} 词，{out.stat().st_size} 字节")


if __name__ == "__main__":
    main()
