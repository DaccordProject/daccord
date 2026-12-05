/// Non-web embed helpers: native apps are never embedded.
library;

bool isFramedPage() => false;

bool readEmbedFlag() => false;

void writeEmbedFlag(bool embed) {}
