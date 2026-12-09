"""Customize compiled user-facing strings while retaining upstream localization keys."""

import json
from pathlib import Path
import re

APP_ROOT = Path(__file__).resolve().parents[1]
BRAND_TEXT = re.compile(
    r"(?P<keep>[a-z][a-z0-9+.-]*://[^\s<>\])]+"
    r"|(?<![A-Za-z0-9_/])Poki (?:Setup|Runner|MCP)(?![A-Za-z0-9_])"
    r"|(?<![A-Za-z0-9_])Set up Poki(?= or Renew))"
    r"|夏[铭銘][贰貳]"
    r"|(?<![A-Za-z0-9_/.@-])(?:XiaMingEr|Poki|Nora)"
    r"(?![A-Za-z0-9_/@-]|\.[A-Za-z0-9_])",
    re.IGNORECASE,
)
LOCALES = ("en", "zh-Hans", "zh-Hant")
IN_APP_SETUP = ("In xiavis’s connection settings.", "在 xiavis 的连接设置中。", "在 xiavis 的連線設定中。")
COPY = {
    "AppShortcuts": {
        "Ask ${applicationName} a question": (
            "Ask ${applicationName} a question", "向 ${applicationName} 提问", "向 ${applicationName} 提問"
        ),
    },
    "Entry": {
        "Ask xiavis": ("Ask xiavis", "向 xiavis 提问", "向 xiavis 提問"),
        "Talk to xiavis": ("Talk to xiavis", "和 xiavis 说话", "和 xiavis 說話"),
        "xiavis Anytime": ("xiavis Anytime", "随时和 xiavis 说话", "隨時和 xiavis 說話"),
        "Open xiavis with your question in the message field.": (
            "Open xiavis with your question in the message field.",
            "打开 xiavis，并在消息输入框中填入你的问题。",
            "開啟 xiavis，並在訊息輸入框中填入你的問題。",
        ),
        "What would you like to ask xiavis?": (
            "What would you like to ask xiavis?", "你想问 xiavis 什么？", "你想問 xiavis 什麼？"
        ),
        "Start a voice conversation with xiavis. Run this shortcut again to end the conversation.": (
            "Start a voice conversation with xiavis. Run this shortcut again to end the conversation.",
            "开始与 xiavis 语音对话。再次运行此快捷指令可结束对话。",
            "開始與 xiavis 語音對話。再次執行此捷徑可結束對話。",
        ),
        "Settings › Action Button › Shortcut › xiavis Anytime": (
            "Settings › Action Button › Shortcut › xiavis Anytime",
            "设置 › 操作按钮 › 快捷指令 › 随时和 xiavis 说话",
            "設定 › 動作按鈕 › 捷徑 › 隨時和 xiavis 說話",
        ),
        "Press and hold the Action button to talk with xiavis without leaving the current app. Press and hold it again to end the conversation. Use Talk to xiavis in Controls to open the app, or Ask xiavis to prefill a question. Talk to xiavis is also available in Control Center and on the Lock Screen.": (
            "Press and hold the Action button to talk with xiavis without leaving the current app. Press and hold it again to end the conversation. Use Talk to xiavis in Controls to open the app, or Ask xiavis to prefill a question. Talk to xiavis is also available in Control Center and on the Lock Screen.",
            "长按操作按钮即可在当前 App 中与 xiavis 对话，再长按一次可结束。也可以在控制功能中选择「和 xiavis 说话」来打开 App，或用「向 xiavis 提问」预填问题。「和 xiavis 说话」也可以添加到控制中心和锁屏。",
            "長按動作按鈕即可在目前的 App 中與 xiavis 對話，再長按一次可結束。也可以在控制項中選擇「和 xiavis 說話」來開啟 App，或用「向 xiavis 提問」預先填入問題。「和 xiavis 說話」也可以加入控制中心和鎖定畫面。",
        ),
    },
    "LiveActivity": {
        "In Poki's setup.": IN_APP_SETUP,
    },
    "Localizable": {
        "In Poki's setup.": IN_APP_SETUP,
        "ask_poki Tool": ("Delegate to built-in assistant", "委托给内置助手", "委託給內建助理"),
        "What would you like to ask xiavis?": (
            "What would you like to ask xiavis?", "你想问 xiavis 什么？", "你想問 xiavis 什麼？"
        ),
        "Choose a model for xiavis. Tap to open Settings › Models.": (
            "Choose a model for xiavis. Tap to open Settings › Models.",
            "请为 xiavis 选择模型。轻点打开「设置 › 模型」。",
            "請為 xiavis 選擇模型。點一下開啟「設定 › 模型」。",
        ),
        "xiavis needs a model account before replying.": (
            "xiavis needs a model account before replying.",
            "请先为 xiavis 配置模型账号。",
            "請先為 xiavis 設定模型帳號。",
        ),
        "xiavis is replying": ("xiavis is replying", "xiavis 正在回复", "xiavis 正在回覆"),
        "xiavis is typing": ("xiavis is typing", "xiavis 正在输入", "xiavis 正在輸入"),
        "Message xiavis": ("Message xiavis", "给 xiavis 发消息", "傳訊息給 xiavis"),
        "Talk to xiavis": ("Talk to xiavis", "和 xiavis 说话", "和 xiavis 說話"),
        "Mute xiavis voice": ("Mute xiavis voice", "将 xiavis 设为静音", "將 xiavis 設為靜音"),
        "The waveform starts a live conversation with xiavis. The microphone next to the message field dictates text that you can review before sending.": (
            "The waveform starts a live conversation with xiavis. The microphone next to the message field dictates text that you can review before sending.",
            "波形按钮可启动与 xiavis 的实时语音对话。消息输入框旁的麦克风可将语音转成文字，确认后再发送。",
            "波形按鈕可啟動與 xiavis 的即時語音對話。訊息輸入框旁的麥克風可將語音轉成文字，確認後再傳送。",
        ),
        "Allow xiavis to use the microphone and speech recognition in Settings.": (
            "Allow xiavis to use the microphone and speech recognition in Settings.",
            "请在系统设置中允许 xiavis 使用麦克风和语音识别。",
            "請在系統設定中允許 xiavis 使用麥克風和語音辨識。",
        ),
    },
}


def brand(value):
    return BRAND_TEXT.sub(lambda match: match.group("keep") or "xiavis", value)


def brand_values(value):
    if isinstance(value, dict):
        if isinstance(value.get("value"), str):
            value["value"] = brand(value["value"])
        for item in value.values():
            brand_values(item)
    elif isinstance(value, list):
        for item in value:
            brand_values(item)


def apply(path):
    catalog = json.loads(path.read_text(encoding="utf-8"))
    original = json.dumps(catalog, ensure_ascii=False, indent=2) + "\n"
    strings = catalog.get("strings", {})
    for key, entry in strings.items():
        if entry.get("shouldTranslate") is False:
            continue
        translations = entry.get("localizations", {})
        brand_values(translations)
        title = brand(key)
        if title == key:
            continue
        for language in LOCALES:
            translations.setdefault(language, {"stringUnit": {"state": "translated", "value": title}})
        entry["localizations"] = translations
    for key, values in COPY.get(path.stem, {}).items():
        translations = strings.setdefault(key, {}).setdefault("localizations", {})
        for language, value in zip(LOCALES, values):
            translations[language] = {"stringUnit": {"state": "translated", "value": value}}
    updated = json.dumps(catalog, ensure_ascii=False, indent=2) + "\n"
    if updated != original:
        path.write_text(updated, encoding="utf-8")


if __name__ == "__main__":
    for catalog in sorted(APP_ROOT.rglob("*.xcstrings")):
        apply(catalog)
