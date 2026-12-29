"""Short, direction-specific instructions and demonstrations for llama.cpp."""

import re

from app.language.suffix import PAIR
from app.llm.adapters.base import Message

ENGLISH = {"英语", "英文", "en", "english"}
JAPANESE = {"日语", "日文", "ja", "japanese"}


def pair(query, answer):
    return Message(role="user", content=query), Message(role="assistant", content=answer)


def direction(raw, source, target, suffix, chinese_targets):
    core = raw.strip()
    match = PAIR.search(core) if suffix else None
    if match and (match[1] or match[2]).strip() == suffix:
        core = core[: match.start()].rstrip()
    if source != "auto":
        return core, source.casefold() in chinese_targets
    requested = target if target != "auto" else suffix
    if requested and requested.casefold() in chinese_targets:
        return core, False
    return core, bool(
        re.search(r"[\u4e00-\u9fff]", core) and not re.search(r"[\u3040-\u30ff\uac00-\ud7af]", core)
    )


def a1(raw, target, chinese_targets):
    rule = (
        "严格按 A1 词典格式：首行用【】标明原词语言，紧接原词；第二行写发音"
        "（英语音标、日语假名、其他宽式 IPA）。空一行写 **释义**：，换行按 1. （词性） 释义 编号。"
        "严禁将原词语言判断为与输出语言相同。禁止添加例句、注释或重复释义。"
    )
    if target != "auto" and target.casefold() not in chinese_targets:
        return rule + f"释义必须用{target}撰写，保留原词、原发音和标题 **释义**：。", (), raw
    history = pair(
        "eigenvalue",
        "【英语】eigenvalue\n/ˈaɪɡənˌvæljuː/\n\n**释义**：\n"
        "1. （名词） 本征值；特征值（量子力学与线性代数中算符作用于本征态对应的标量）。\n"
        "2. （名词） 固有值（微分方程与振动系统分析中的特征参数）。",
    ) + pair(
        "Welle",
        "【德语】Welle\n/ˈvɛlə/\n\n**释义**：\n"
        "1. （名词） 波；波动（物理学中能量在介质或场中传播的周期性扰动）。\n"
        "2. （名词） 轴（机械工程中的传动部件）。",
    )
    return rule + f"用{'中文' if target == 'auto' else target}释义。", history, raw


def a2(core, target):
    rule = (
        f"严格按 A2 词典格式：首行中文原词后接 -> 【{target}】，空一行写 **可能的翻译**：。"
        "逐行列出常见译法，格式如下：\n1. 译词（词性）\n  - 发音：英语音标、日语罗马音或其他宽式 IPA"
        "\n  - 使用场景：（场景）\n  - 例句：（目标语例句）"
    )
    query = core
    if target.casefold() in JAPANESE:
        answer = (
            "本征态 -> 【日语】\n\n**可能的翻译**：\n1. 固有状態（名词）\n"
            "  - 发音：koyū jōtai\n  - 使用场景：（量子力学中表示算符对应的本征量子态）\n"
            "  - 例句：（測定により系はハミルトニアンの固有状態に収束する。）"
        )
    else:
        answer = (
            "本征态 -> 【英语】\n\n**可能的翻译**：\n1. eigenstate（名词）\n"
            "  - 发音：/ˈaɪɡənsteɪt/\n  - 使用场景：（量子力学中表示算符对应的本征量子态）\n"
            "  - 例句：（The system collapses into an eigenstate of the Hamiltonian upon measurement.）"
        )
        if target.casefold() not in ENGLISH:
            query = f"请将中文词「{core}」按上述 A2 词典格式翻译为「{target}」，不要输出英语！"
    return rule, pair("本征态", answer), query


def text(raw, chinese, target, chinese_targets):
    layout = "只输出一个前缀，】后加一个半角空格再写译文。原样保留公式、符号和保护标记。"
    if chinese:
        history = ()
        if target.casefold() in ENGLISH:
            history = pair(
                "请翻译为英语：\n量子退相干限制了量子比特的寿命。",
                "【英语】 Quantum decoherence limits the lifetime of qubits.",
            )
        rule = f"将中文翻译为{target}，前缀为【{target}】。严禁将输入语言判断为{target}。"
        anchor = f"请翻译为{target}：\n"
    elif target.casefold() in chinese_targets:
        rule = "识别外语源语言并译为简体中文，用【】标明源语言，严禁将输入语言判断为中文。禁止复述原文。"
        anchor = "请将以下外语翻译为简体中文：\n"
        history = pair(
            anchor + r"The ground-state energy is $E_0 = \frac{1}{2}\hbar\omega$.",
            r"【英语】 基态能量为 $E_0 = \frac{1}{2}\hbar\omega$。",
        ) + pair(
            anchor + "La susceptibilité magnétique mesure la réponse du matériau.",
            "【法语】 磁化率衡量材料的响应。",
        )
    else:
        rule = f"识别源语言并翻译为{target}，前缀为【源语言 -> {target}】。严禁将源语言判断为{target}。"
        anchor = f"请将以下文本翻译为{target}：\n"
        history = pair(
            "请将以下文本翻译为法语：\nEnergy is conserved.",
            "【英语 -> 法语】 L’énergie se conserve.",
        )
    return rule + layout, history, anchor + raw


def document(raw, target, probe):
    route = (
        f"目标语言为{target}。" if target and target != "auto" else "中文译为英语，非中文译为中文。"
    )
    if probe:
        rule = "只判断文档源语言和翻译方向，严禁将 source 判断为与 target 相同。只输出 JSON，语言写实际名称，存疑原因写入 uncertainty，否则填 null。"
        history = pair(
            "In quantum mechanics, the Hamiltonian governs time evolution.",
            '{"source":"英语","target":"中文","uncertainty":null}',
        )
    else:
        rule = (
            "只翻译当前块正文和图注，输出 Markdown，保留结构、标题、顺序、列表层级、表格列、公式和符号。"
            "严禁将输入语言判断为与输出语言相同。禁止语言前缀和复述上下文。"
        )
        history = ()
    return rule + route, history, raw
