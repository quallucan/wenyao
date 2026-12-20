enum PdfParserMode { local_text, vlm, ocr }

extension PdfParserModeDisplayLabel on PdfParserMode {
  String get displayLabel => switch (this) {
    PdfParserMode.local_text => '本地文本解析（本地免费，但仅用于简单排版）',
    PdfParserMode.vlm => '视觉大模型（VLM，公式与版面精准）',
    PdfParserMode.ocr => '专用 OCR 模型（扫描件与复杂论文推荐）',
  };
}
