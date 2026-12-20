enum PdfParserMode { local_text, vlm, ocr }

extension PdfParserModeDisplayLabel on PdfParserMode {
  String get displayLabel => switch (this) {
    PdfParserMode.local_text => '本地文本解析（快速免费）',
    PdfParserMode.vlm => '视觉大模型（VLM，公式与版面精准）',
    PdfParserMode.ocr => '专用 OCR 模型（扫描件与复杂论文推荐）',
  };
}
