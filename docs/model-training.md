# 训练并打包自己的 Nova 语言模型

本文说明如何准备一个能被 Nova（`1.0.6`）加载的本地语言模型，并打包成 `.novaplugin`。manifest 字段的完整说明、校验规则和重排模型见 [plugin-guide.md](plugin-guide.md) 的「`model`」一节。

## 两种推理模式（由 GGUF 文件决定）

Nova 加载 `model.gguf` 后，按文件里的模型结构和词表自动选择推理方式。manifest 里的 `arch` 只在插件管理器里显示，不影响选择；分词器也从 GGUF 文件里读，不需要另带 `tokenizer.json`。

- **模式 A：字对齐束搜索（快）**。词表里每个汉字是一个 token，可以另带一批 ASCII 的 BPE token。gpt2-chinese，以及「单字 + ASCII BPE」词表的 Llama 结构小模型属于这一类。每按一个键的计算量最少，速度和准确率最好。
- **模式 B：整句重排（通用）**。通用 BPE / SentencePiece 词表（Qwen2.5、Qwen3、Qwen3.5、MiniCPM、Llama-3.2 等），以及 Qwen3.5 这类混合结构。词表里的 token 不和汉字一一对应，Nova 用整句重排的方式打分，不必改词表就能用。

`arch` 字段建议照实填写，方便用户在插件管理器里看到模型结构。可选值：

| `arch` | 典型模型 |
| --- | --- |
| `gpt2` | gpt2-chinese 系列（如 `uer/gpt2-chinese-cluecorpussmall`） |
| `llama` | 自训的 Llama 结构小模型；Llama-3.2 等通用 BPE 模型 |
| `qwen2` | Qwen2.5（如 Qwen2.5-0.5B） |
| `qwen3` | Qwen3（如 Qwen3-0.6B）、MiniCPM 等同结构模型 |
| `qwen35` | Qwen3.5（如 Qwen3.5-0.8B，混合结构） |

填其他值时校验报错：`arch 只能是 gpt2、llama、qwen2、qwen3 或 qwen35，现在是 <arch>`。

## 怎么选

- **想要最好的输入速度和准确率**：走模式 A。选一个字对齐词表的小模型（例如 `uer/gpt2-chinese-cluecorpussmall`），用你自己的语料微调。本仓库提供了起步脚本 [scripts/train_gpt2_lora.py](../scripts/train_gpt2_lora.py)。
- **想直接用现成的模型，或不想动词表**：走模式 B。可以直接用原版，也可以用 LoRA 微调后的 Qwen3-0.6B、Qwen3.5-0.8B、Qwen2.5-0.5B、MiniCPM5-1B。

需要知道的：

- 模式 B 每按一个键都比模式 A 慢。
- 混合结构（qwen35）是几种里最重的。
- 参数量越大越慢。小模型加量化通常更合适。
- 重排模型（`role: reranker`）只在主模型走模式 A 时才会被调用，见 plugin-guide.md。
- 第三方模型插件**默认关闭**，用户导入后要确认来源再手动开启。

## 步骤一：微调（可选）

模式 A 的起步命令：

```bash
pip install torch transformers peft datasets accelerate
python3 scripts/train_gpt2_lora.py \
  --corpus my_corpus.txt \
  --output-dir out/gpt2-chinese-ime \
  --epochs 3 --lr 2e-4 --rank 16
```

语料是 UTF-8 纯文本，每行一句或一段。脚本会合并 LoRA，在 `out/gpt2-chinese-ime/merged/` 保存完整的 Hugging Face 模型目录，可以直接转换。

模式 B 的模型可以用 `peft` 或你习惯的训练框架做 LoRA，最后同样合并成完整的 HF 目录。

请只用你有权使用的语料，并遵守基础模型的许可证。

## 步骤二：转成 GGUF 并量化

用 [llama.cpp](https://github.com/ggml-org/llama.cpp) 的转换脚本：

```bash
python3 convert_hf_to_gguf.py out/gpt2-chinese-ime/merged --outfile model-f16.gguf --outtype f16
llama-quantize model-f16.gguf model.gguf Q8_0      # 质量优先
llama-quantize model-f16.gguf model.gguf Q4_K_M    # 体积优先
```

Q8_0 更接近原始质量，Q4_K_M 体积更小、通常也更快。建议两种都试，用自己的语料比较效果。

## 步骤三：打包成 `.novaplugin`

文件夹名必须等于 `id`。结构：

```text
my-model/
  manifest.yaml
  README.md
  model.gguf          # 非空，文件头前 4 字节必须是 ASCII GGUF
```

`manifest.yaml` 示例：

```yaml
id: my-model
type: model
name: 我的输入法语言模型
description: 用日常聊天语料微调的 gpt2-chinese 模型
version: 1.0.0
author: 你的名字
license: Apache-2.0
min_nova: 1.0.6
arch: gpt2
files:
  README.md: <sha256>
  model.gguf: <sha256>
```

可选的调节字段（不写就用 Nova 的默认值，第三方模型拿不准时建议不写）：

- `tau`：词块在候选整句里的份额低于它就标橙（提示用户这里可能打错了）。默认 `0.075`。
- `repick_tau`：某块当前写法的份额低于它、且另一种写法份额更大时，模型直接把它改成那种写法。默认 `0.2`。

两者都要写成 `0.` 开头、严格在 0 和 1 之间的小数。`tokenizer`、`context`、`charmap`、`rare` 能通过校验，但引擎不使用。

`eval:` 可以自报一组评测成绩（`dataset`、`exact`、`strict`），只用于在插件管理器里显示，写法见 plugin-guide.md。

回填哈希、校验并打包：

```bash
python3 scripts/novaplugin.py seal my-model
python3 scripts/novaplugin.py check my-model --quanpin scripts/nova_quanpin.txt
python3 scripts/novaplugin.py pack my-model my-model.novaplugin --quanpin scripts/nova_quanpin.txt
```

然后在 Nova 的插件管理器里导入 `my-model.novaplugin`，手动开启后试用。

如需上架到 Nova 插件市场，把 `my-model.novaplugin` 上传到 GitHub Release，在本仓库根目录的 `external.json` 里登记下载链接、字节数和 SHA-256，运行 `python3 scripts/build_registry.py` 刷新 `registry.json` 后提交 Pull Request。插件中心拒绝下载超过 4 GiB 的模型包。

## 常见问题

- **校验提示 `arch` 不对**：只能写 `gpt2`、`llama`、`qwen2`、`qwen3`、`qwen35` 之一。
- **校验提示 `.json` 文件不允许**：只有 `type: model` 插件可以带 `.json`。模型插件也不需要带分词器文件。
- **转换失败**：先确认 llama.cpp 是最新版，并且支持该模型结构。
- **输入变卡**：换更小的模型，或换更低位的量化。模式 B 的模型尤其如此。
