#include "tree_sitter/parser.h"

enum TokenType {
    INLINE_BAR,
};

void *tree_sitter_linea_external_scanner_create(void) {
    return NULL;
}

void tree_sitter_linea_external_scanner_destroy(void *payload) {
    (void)payload;
}

unsigned tree_sitter_linea_external_scanner_serialize(void *payload, char *buffer) {
    (void)payload;
    (void)buffer;
    return 0;
}

void tree_sitter_linea_external_scanner_deserialize(void *payload, const char *buffer, unsigned length) {
    (void)payload;
    (void)buffer;
    (void)length;
}

bool tree_sitter_linea_external_scanner_scan(void *payload, TSLexer *lexer, const bool *valid_symbols) {
    (void)payload;
    if (!valid_symbols[INLINE_BAR]) return false;

    // An infix bar belongs on the left operand's line. Skip horizontal
    // whitespace without attaching it to the bar or to another token.
    while (lexer->lookahead == ' ' || lexer->lookahead == '\t') lexer->advance(lexer, true);
    if (lexer->lookahead != '|') return false;
    lexer->advance(lexer, false);
    if (lexer->lookahead == '|') return false;

    lexer->mark_end(lexer);
    lexer->result_symbol = INLINE_BAR;
    return true;
}
