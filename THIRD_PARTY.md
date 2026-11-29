# 第三方组件

安装程序按 [dependencies.json](dependencies.json) 中固定的版本和 SHA-256 下载第三方组件。下载包中的许可和元数据随组件保存在安装目录的 `runtime` 下。

| 组件 | 用途 | 上游 |
| --- | --- | --- |
| CPython 3.14.10 Windows embeddable distribution | 私有 Python 运行环境 | [Python.org](https://www.python.org/downloads/windows/) |
| CTranslate2 4.9.1 | 本机模型推理 | [OpenNMT/CTranslate2](https://github.com/OpenNMT/CTranslate2) |
| SentencePiece 0.2.3 | 分词 | [google/sentencepiece](https://github.com/google/sentencepiece) |
| NumPy 2.5.5 | CTranslate2 的数值依赖 | [numpy/numpy](https://github.com/numpy/numpy) |
| PyYAML 6.0.4 | CTranslate2 的 YAML 依赖 | [yaml/pyyaml](https://github.com/yaml/pyyaml) |
| Argos Translate English → Chinese 1.9 | 英译中模型 | [Argos 模型索引](https://github.com/argosopentech/argospm-index) |

Argos 包中的说明将原始 OPUS 模型归于 Jörg Tiedemann 和 Santhosh Thottingal，并标注 CC BY 4.0。安装时保留了模型包原有的 README。相关论文为 *OPUS-MT — Building open translation services for the World*，发表于 EAMT 2020。[论文](https://aclanthology.org/2020.eamt-1.61/) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)

本项目是独立开发的社区工具。Codex、ChatGPT 和 tldraw 的名称用于说明兼容应用和举例。
