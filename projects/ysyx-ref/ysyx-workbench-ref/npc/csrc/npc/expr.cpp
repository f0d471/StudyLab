#include "sdb.hpp"

#include <cctype>
#include <cerrno>
#include <climits>
#include <cstdlib>
#include <cstring>
#include <sstream>

// ---------- Expression Evaluator ----------
namespace {
enum TokKind {
  TOK_NUM, TOK_REG, TOK_PLUS, TOK_MINUS, TOK_MUL, TOK_DIV,
  TOK_EQ, TOK_NE, TOK_AND, TOK_LP, TOK_RP, TOK_NEG, TOK_DEREF
};
struct Tok {
  TokKind kind;
  uint32_t val = 0;
};

bool lookup_reg(const std::string &name, const uint32_t gpr[16], uint32_t pc, uint32_t &out) {
  if (name == "pc") { out = pc; return true; }
  if (name == "0" || name == "zero" || name == "x0") { out = 0; return true; }
  for (int i = 1; i < 16; i++) {
    if (name == kRegNames[i]) { out = gpr[i]; return true; }
    if (name == ("x" + std::to_string(i))) { out = gpr[i]; return true; }
  }
  return false;
}

bool tokenize(const std::string &s, const uint32_t gpr[16], uint32_t pc, std::vector<Tok> &out, std::string &err) {
  size_t i = 0;
  while (i < s.size()) {
    if (std::isspace((unsigned char)s[i])) { i++; continue; }
    if (i + 1 < s.size() && s[i] == '=' && s[i + 1] == '=') { out.push_back({TOK_EQ, 0}); i += 2; continue; }
    if (i + 1 < s.size() && s[i] == '!' && s[i + 1] == '=') { out.push_back({TOK_NE, 0}); i += 2; continue; }
    if (i + 1 < s.size() && s[i] == '&' && s[i + 1] == '&') { out.push_back({TOK_AND, 0}); i += 2; continue; }
    if (s[i] == '+') { out.push_back({TOK_PLUS, 0}); i++; continue; }
    if (s[i] == '-') { out.push_back({TOK_MINUS, 0}); i++; continue; }
    if (s[i] == '*') { out.push_back({TOK_MUL, 0}); i++; continue; }
    if (s[i] == '/') { out.push_back({TOK_DIV, 0}); i++; continue; }
    if (s[i] == '(') { out.push_back({TOK_LP, 0}); i++; continue; }
    if (s[i] == ')') { out.push_back({TOK_RP, 0}); i++; continue; }
    if (s[i] == '$') {
      i++;
      size_t st = i;
      while (i < s.size() && (std::isalnum((unsigned char)s[i]) || s[i] == '_')) i++;
      std::string rname = s.substr(st, i - st);
      uint32_t val = 0;
      if (!lookup_reg(rname, gpr, pc, val)) {
        err = "unknown register '$" + rname + "'";
        return false;
      }
      out.push_back({TOK_REG, val});
      continue;
    }
    if (std::isdigit((unsigned char)s[i])) {
      errno = 0;
      char *end = nullptr;
      unsigned long v = std::strtoul(s.c_str() + i, &end, 0);
      if (errno != 0 || v > UINT32_MAX || end == s.c_str() + i) {
        err = "invalid integer literal";
        return false;
      }
      out.push_back({TOK_NUM, (uint32_t)v});
      i = (size_t)(end - s.c_str());
      continue;
    }
    err = std::string("unexpected character '") + s[i] + "'";
    return false;
  }
  if (out.empty()) {
    err = "empty expression";
    return false;
  }
  // Disambiguate unary '-' and '*'
  for (size_t k = 0; k < out.size(); k++) {
    bool prev_is_val = (k > 0) && (out[k - 1].kind == TOK_NUM || out[k - 1].kind == TOK_REG || out[k - 1].kind == TOK_RP);
    if (!prev_is_val && out[k].kind == TOK_MINUS) out[k].kind = TOK_NEG;
    if (!prev_is_val && out[k].kind == TOK_MUL) out[k].kind = TOK_DEREF;
  }
  return true;
}

struct Parser {
  const std::vector<Tok> &t;
  const MemAndDevices &mem;
  size_t pos = 0;
  std::string err;
  bool execute = true;

  bool parse_primary(uint32_t &v) {
    if (pos >= t.size()) { err = "unexpected end of expression"; return false; }
    if (t[pos].kind == TOK_NUM || t[pos].kind == TOK_REG) {
      v = t[pos++].val;
      return true;
    }
    if (t[pos].kind == TOK_LP) {
      pos++;
      if (!parse_and(v)) return false;
      if (pos >= t.size() || t[pos].kind != TOK_RP) { err = "missing ')'"; return false; }
      pos++;
      return true;
    }
    err = "expected value or '('";
    return false;
  }

  bool parse_unary(uint32_t &v) {
    if (pos < t.size() && t[pos].kind == TOK_NEG) {
      pos++;
      uint32_t inner = 0;
      if (!parse_unary(inner)) return false;
      v = 0u - inner;
      return true;
    }
    if (pos < t.size() && t[pos].kind == TOK_DEREF) {
      pos++;
      uint32_t addr = 0;
      if (!parse_unary(addr)) return false;
      if (!execute) { v = 0; return true; }
      if ((addr & 3u) != 0 || !mem.peek_word(addr, v)) {
        std::ostringstream oss;
        oss << std::hex << "invalid dereference address 0x" << addr;
        err = oss.str();
        return false;
      }
      return true;
    }
    return parse_primary(v);
  }

  bool parse_mul(uint32_t &v) {
    if (!parse_unary(v)) return false;
    while (pos < t.size() && (t[pos].kind == TOK_MUL || t[pos].kind == TOK_DIV)) {
      TokKind op = t[pos++].kind;
      uint32_t rhs = 0;
      if (!parse_unary(rhs)) return false;
      if (!execute) continue;
      if (op == TOK_MUL) v = v * rhs;
      else {
        if (rhs == 0) { err = "division by zero"; return false; }
        v = v / rhs;
      }
    }
    return true;
  }

  bool parse_add(uint32_t &v) {
    if (!parse_mul(v)) return false;
    while (pos < t.size() && (t[pos].kind == TOK_PLUS || t[pos].kind == TOK_MINUS)) {
      TokKind op = t[pos++].kind;
      uint32_t rhs = 0;
      if (!parse_mul(rhs)) return false;
      v = (op == TOK_PLUS) ? (v + rhs) : (v - rhs);
    }
    return true;
  }

  bool parse_eq(uint32_t &v) {
    if (!parse_add(v)) return false;
    while (pos < t.size() && (t[pos].kind == TOK_EQ || t[pos].kind == TOK_NE)) {
      TokKind op = t[pos++].kind;
      uint32_t rhs = 0;
      if (!parse_add(rhs)) return false;
      v = (op == TOK_EQ) ? (v == rhs ? 1u : 0u) : (v != rhs ? 1u : 0u);
    }
    return true;
  }

  bool parse_and(uint32_t &v) {
    if (!parse_eq(v)) return false;
    while (pos < t.size() && t[pos].kind == TOK_AND) {
      pos++;
      // Always consume the RHS grammar. Suppress only accesses and arithmetic faults.
      const bool outer = execute;
      execute = outer && v != 0;
      uint32_t rhs = 0;
      if (!parse_eq(rhs)) return false;
      execute = outer;
      v = v != 0 && rhs != 0;
    }
    return true;
  }
};
} // namespace

bool Sdb::eval_expr(
    const std::string &expr,
    const uint32_t gpr[16],
    uint32_t pc,
    const MemAndDevices &mem,
    uint32_t &out,
    std::string &err) const {
  std::vector<Tok> toks;
  if (!tokenize(expr, gpr, pc, toks, err)) return false;
  if (toks.size() > 512) { err = "expression too long"; return false; }
  Parser p{toks, mem, 0, {}};
  if (!p.parse_and(out)) { err = p.err; return false; }
  if (p.pos != toks.size()) { err = "trailing tokens in expression"; return false; }
  return true;
}
