// Native subprocess coverage. Target probes compile C; no target code executes.
#include "llvm/Support/JSON.h"
#include "llvm/Support/MemoryBuffer.h"
#include "llvm/Support/Program.h"
#include "llvm/Support/FileSystem.h"
#include "llvm/Support/FormatVariadic.h"
#include "llvm/Support/raw_ostream.h"
#include <cstdlib>
#include <string>
#include <vector>
using namespace llvm;
using Object = json::Object;
using Array = json::Array;
static std::string helper, cc, directory;
static unsigned serial = 0, cases = 0, failed = 0;
static bool check(bool ok, StringRef what) {
  if (!ok) { errs() << "FAIL: " << what << '\n'; ++failed; }
  return ok;
}
static std::string read(StringRef path) {
  auto file = MemoryBuffer::getFile(path);
  if (!file) { check(false, "read child output"); return ""; }
  return (*file)->getBuffer().str();
}
struct Result { int code; std::string text; };
static Result execute(const std::vector<std::string> &arguments, StringRef input) {
  const auto stem = directory + "/child-" + std::to_string(serial++);
  const auto in = stem + ".stdin", out = stem + ".stdout", err = stem + ".stderr";
  std::error_code ec;
  { raw_fd_ostream file(in, ec); if (ec) std::exit(2); file << input; }
  std::vector<StringRef> args;
  for (const auto &arg : arguments) args.push_back(arg);
  std::optional<StringRef> redirects[] = {in, out, err};
  std::string message;
  bool executionFailed = false;
  const auto code = sys::ExecuteAndWait(arguments[0], args, std::nullopt, redirects,
                                       15, 0, &message, &executionFailed);
  if (executionFailed) check(false, "child spawn failed: " + message);
  return {code, read(out)};
}
static std::string quotedAfter(StringRef text, StringRef prefix) {
  const auto start = text.find(prefix);
  if (start == StringRef::npos) return "";
  auto tail = text.drop_front(start + prefix.size());
  const auto end = tail.find('"');
  return end == StringRef::npos ? "" : tail.take_front(end).str();
}
static Object probe(StringRef triple, ArrayRef<StringRef> flags) {
  std::vector<std::string> args{cc, "-target", triple.str()};
  for (auto flag : flags) args.push_back(flag.str());
  for (auto flag : {"-S", "-emit-llvm", "-x", "c", "-", "-o", "-"}) args.push_back(flag);
  auto result = execute(args, "void __linea_target_probe(void) {}\n");
  check(result.code == 0, "CC target probe");
  Object target{{"triple", quotedAfter(result.text, "target triple = \"")},
                {"layout", quotedAfter(result.text, "target datalayout = \"")}};
  for (auto key : {"cpu", "features"}) {
    const auto value = quotedAfter(result.text, std::string("\"target-") + key + "\"=\"");
    target[key] = value.empty() ? json::Value(nullptr) : json::Value(value);
  }
  return target;
}
static Object op(unsigned id, StringRef name, Array deps = {}, StringRef kind = "float", unsigned bits = 32) {
  Object result{{"id", id}, {"op", name}, {"kind", kind}, {"bits", bits}, {"deps", std::move(deps)}};
  if (name == "load" || name == "store" || name == "gather" || name == "scatter" || name == "affine_load" || name == "affine_store" || name == "affine_store_pair") result["alignment"] = 4;
  return result;
}
static Object request(const Object &target) {
  Array ops;
  ops.push_back(op(1, "load")); ops.push_back(op(2, "broadcast"));
  ops.push_back(op(3, "add", Array{1, 2})); ops.push_back(op(4, "lt", Array{3}));
  ops.push_back(op(5, "select", Array{4, 3})); ops.push_back(op(6, "store", Array{5}));
  return Object{{"protocol", 3}, {"policy", 1}, {"request_digest", "caller-owned-proof-digest"},
                {"target", json::Value(Object(target))}, {"regions", Array{Object{{"id", 19}, {"count", uint64_t(65536)}, {"ops", std::move(ops)}}}}};
}
static json::Value invoke(StringRef payload, int expected) {
  auto result = execute({helper}, payload);
  check(result.code == expected, "helper exit classification");
  auto parsed = json::parse(result.text);
  if (!parsed) { consumeError(parsed.takeError()); check(false, "response JSON"); return Object{}; }
  return std::move(*parsed);
}
static json::Value invoke(const Object &q, int expected = 0) {
  return invoke(formatv("{0}", json::Value(Object(q))).str(), expected);
}
static bool status(const json::Value &value, StringRef expected) {
  auto *o = value.getAsObject(); return o && o->getString("status") == expected;
}
int main(int argc, char **argv) {
  if (argc != 4) { errs() << "usage: protocol-test HELPER CC EVIDENCE-DIR\n"; return 2; }
  helper = argv[1]; cc = argv[2]; directory = argv[3];
  if (sys::fs::create_directories(directory)) return 2;
  const auto arm = probe("aarch64-unknown-linux-gnu", {"-mcpu=generic"});
  const auto x86 = probe("x86_64-unknown-linux-gnu", {"-march=x86-64", "-mavx2"});
  ++cases;
  for (StringRef malformed : {"{", "[]", "{}"}) check(status(invoke(malformed, 2), "protocol_error"), "malformed input");
  ++cases;
  auto oldRequest = request(arm);
  oldRequest["protocol"] = 2;
  const auto oldResult = invoke(oldRequest, 2);
  const auto *oldReply = oldResult.getAsObject();
  check(oldReply && status(oldResult, "protocol_error") &&
            oldReply->getInteger("protocol") == 3 &&
            oldReply->getString("reason") == "unsupported_version",
        "previous protocol request is refused before planning");
  ++cases;
  for (unsigned mutation = 0; mutation < 5; ++mutation) {
    auto q = request(arm); auto &region = (*q.getArray("regions"))[0];
    if (mutation == 0) q["protocol"] = 1;
    if (mutation == 1) q["extra"] = true;
    if (mutation == 2) (*region.getAsObject()->getArray("ops"))[0].getAsObject()->operator[]("deps") = Array{999};
    if (mutation == 3) (*region.getAsObject()->getArray("ops"))[0].getAsObject()->operator[]("alignment") = 3;
    if (mutation == 4) { auto duplicate = region; q.getArray("regions")->push_back(std::move(duplicate)); }
    check(status(invoke(q, 2), "protocol_error"), "version/graph validation");
  }
  ++cases;
  for (unsigned mutation = 0; mutation < 4; ++mutation) {
    auto q = request(arm); auto *t = q.getObject("target");
    if (mutation == 0) (*t)["triple"] = "not-a-real-target";
    if (mutation == 1) (*t)["cpu"] = "not-a-real-cpu";
    if (mutation == 2) (*t)["features"] = "+not-a-real-feature";
    if (mutation == 3) (*t)["layout"] = "e-p:7:7";
    check(status(invoke(q, 3), "target_error"), "invalid target classification");
  }
  ++cases;
  std::vector<json::Value> outputs;
  for (const auto *target : {&arm, &x86}) {
    auto q = request(*target); auto result = invoke(q);
    if (!check(status(result, "ok"), "cross-target plan accepted")) continue;
    auto *o = result.getAsObject();
    check(o->getInteger("protocol") == 3, "current wire protocol");
    check(o->getString("request_digest") == "caller-owned-proof-digest", "digest echo");
    auto *echoed = o->get("target");
    check(echoed && *echoed == json::Value(Object(*target)), "exact CC target echo");
    check(o->getBoolean("semantic_legality_certified") == false, "cost-only boundary");
    check(o->getString("llvm_version") == "21.1.8", "pinned LLVM version");
    auto build = o->getString("helper_build_id");
    check(build && build->size() == 64 && build->find_first_not_of("0123456789abcdef") == StringRef::npos, "build identity");
    auto *regions = o->getArray("regions");
    if (!check(regions && regions->size() == 1, "region cardinality")) continue;
    auto *r = (*regions)[0].getAsObject();
    if (!check(r && r->getString("status") == "plan", "requested vector plan")) continue;
    auto *vf = r->getObject("vf");
    check(vf && vf->getInteger("minimum_lanes") >= 2 && vf->getBoolean("scalable") == false, "fixed multi-lane plan");
    check(r->getInteger("id") == 19 && r->getInteger("if") == 1, "opaque ID and IF1");
    check(r->getString("tail") == "scalar_cleanup" && r->getString("cost_model") == "throughput_only_if1", "explicit tail/cost model");
    auto *candidates = r->getArray("candidates"); check(candidates && !candidates->empty(), "target-derived candidates");
    outs() << formatv("cross-target evidence: {0}\n", result);
    outputs.push_back(std::move(result));
  }
  if (check(outputs.size() == 2, "two valid target plans")) {
    check(outputs[0].getAsObject()->getString("target_identity") != outputs[1].getAsObject()->getString("target_identity"), "distinct target identities");
    check(outputs[0].getAsObject()->getInteger("fixed_register_bits") != outputs[1].getAsObject()->getInteger("fixed_register_bits"), "feature-dependent register widths");
  }
  ++cases;
  auto q = request(arm);
  q.getArray("regions")->push_back(Object{{"id", 20}, {"count", uint64_t(65536)}, {"ops", Array{op(81, "opaque_call")}}});
  q.getArray("regions")->push_back(Object{{"id", 21}, {"count", uint64_t(65536)}, {"ops", Array{op(91, "mul", {}, "integer", 16)}}});
  auto result = invoke(q); auto *o = result.getAsObject(); auto *rs = o ? o->getArray("regions") : nullptr;
  if (check(rs && rs->size() == 3, "batch cardinality")) {
    check(status((*rs)[0], "plan") && status((*rs)[1], "refused") && status((*rs)[2], "plan"), "batch mixed outcomes");
    auto *refused = (*rs)[1].getAsObject();
    check(refused && refused->getInteger("operation_id") == 81 && refused->getString("reason") == "unsupported_operation", "blocking opaque operation");
    check((*rs)[2].getAsObject()->getObject("scalar_cost") != nullptr, "integer cost query");
  }
  ++cases;
  for (const auto *target : {&arm, &x86}) {
    for (uint64_t count : {uint64_t(0), uint64_t(1), uint64_t(2), uint64_t(3), uint64_t(5), UINT64_MAX}) {
      auto bounded = request(*target);
      (*bounded.getArray("regions"))[0].getAsObject()->operator[]("count") = count;
      auto answer = invoke(bounded);
      if (!check(status(answer, "ok"), "bounded region request accepted")) continue;
      auto *rows = answer.getAsObject()->getArray("regions");
      if (!check(rows && rows->size() == 1, "bounded region cardinality")) continue;
      const auto *row = (*rows)[0].getAsObject();
      if (!check(row != nullptr, "bounded region object")) continue;
      if (count < 2) {
        check(row->getString("status") == "refused" && row->getString("reason") == "no_fixed_vector_candidate", "no multi-lane candidate for trivial extent");
      } else {
        if (!check(row->getString("status") == "plan", "nontrivial extent has a plan")) continue;
        const auto *vf = row->getObject("vf");
        check(vf && vf->getInteger("minimum_lanes") >= 2 && uint64_t(*vf->getInteger("minimum_lanes")) <= count, "plan executes at least one full vector packet");
        const auto *candidates = row->getArray("candidates");
        if (check(candidates != nullptr, "bounded candidates present"))
          for (const auto &candidate : *candidates) {
            const auto lanes = candidate.getAsObject()->getInteger("vf");
            check(lanes && uint64_t(*lanes) <= count, "every candidate respects extent");
          }
      }
    }
  }
  ++cases;
  for (const auto *target : {&arm, &x86}) {
    for (unsigned bits : {32, 64}) {
      auto strict = request(*target);
      Array operations;
      unsigned next = 1;
      for (StringRef name : {"load", "neg", "ne", "le", "gt", "ge", "uno", "select", "store"})
        operations.push_back(op(next++, name, {}, "float", bits));
      for (StringRef name : {"fptosi", "fptoui"}) {
        auto conversion = op(next++, name, {}, "integer", 32);
        conversion["source_bits"] = bits;
        operations.push_back(std::move(conversion));
      }
      (*strict.getArray("regions"))[0].getAsObject()->operator[]("ops") = std::move(operations);
      auto answer = invoke(strict);
      auto *rows = answer.getAsObject() ? answer.getAsObject()->getArray("regions") : nullptr;
      check(rows && rows->size() == 1 && status((*rows)[0], "plan"), "strict floating primitives have target cost plans");
    }
  }
  ++cases;
  for (const auto *target : {&arm, &x86}) {
    auto lookup = request(*target);
    auto *ops = (*lookup.getArray("regions"))[0].getAsObject()->getArray("ops");
    *ops = Array{op(1, "ult", {}, "integer", 64), op(2, "and", Array{1}, "integer", 1),
                 op(3, "gather", Array{2}, "integer", 32)};
    auto answer = invoke(lookup);
    auto *rows = answer.getAsObject() ? answer.getAsObject()->getArray("regions") : nullptr;
    check(rows && rows->size() == 1 && status((*rows)[0], "plan"), "checked gather has a target cost plan");
    (*ops)[2].getAsObject()->operator[]("alignment") = 3;
    check(status(invoke(lookup, 2), "protocol_error"), "gather alignment must be a power of two");
  }
  ++cases;
  for (const auto *target : {&arm, &x86}) {
    auto strided = request(*target);
    auto *ops = (*strided.getArray("regions"))[0].getAsObject()->getArray("ops");
    *ops = Array{op(1, "gather"), op(2, "add", Array{1}), op(3, "scatter", Array{2})};
    auto answer = invoke(strided);
    auto *rows = answer.getAsObject() ? answer.getAsObject()->getArray("regions") : nullptr;
    check(rows && rows->size() == 1 && status((*rows)[0], "plan"), "strided stores have a target cost plan");
    (*ops)[2].getAsObject()->operator[]("alignment") = 3;
    check(status(invoke(strided, 2), "protocol_error"), "scatter alignment must be a power of two");
  }
  ++cases;
  const auto avx512 = probe("x86_64-unknown-linux-gnu", {"-march=skylake-avx512"});
  for (const auto *target : {&arm, &avx512}) {
    auto affine = request(*target);
    auto *ops = (*affine.getArray("regions"))[0].getAsObject()->getArray("ops");
    *ops = Array{op(1, "affine_load", {}, "float", 32), op(2, "add", Array{1}, "float", 32)};
    auto answer = invoke(affine);
    auto *rows = answer.getAsObject() ? answer.getAsObject()->getArray("regions") : nullptr;
    auto *plan = rows && rows->size() == 1 ? (*rows)[0].getAsObject() : nullptr;
    auto *candidates = plan ? plan->getArray("candidates") : nullptr;
    check(plan && status((*rows)[0], "plan") && candidates && !candidates->empty(),
          "affine reads have target candidates");
    if (candidates) for (const auto &candidate : *candidates) {
      const auto scalar = candidate.getAsObject()->getBoolean("scalar_affine");
      check(scalar && *scalar == (target == &arm),
            "AArch64 scalarizes affine addresses while AVX-512 retains native gathers");
    }
  }
  ++cases;
  for (const auto *target : {&arm, &x86}) {
    auto mixed = request(*target);
    auto &region = *(*mixed.getArray("regions"))[0].getAsObject();
    region["ops"] = Array{op(1, "load"), op(2, "mul", Array{1}), op(3, "store", Array{2}),
                          op(4, "load", {}, "integer", 64), op(5, "add", Array{4}, "integer", 64),
                          op(6, "store", Array{5}, "integer", 64)};
    region["split_wider_vectors"] = true;
    auto answer = invoke(mixed);
    const auto *reply = answer.getAsObject();
    const auto *rows = reply ? reply->getArray("regions") : nullptr;
    if (!check(rows && rows->size() == 1 && status((*rows)[0], "plan"), "mixed-width plan accepted")) continue;
    const auto *candidates = (*rows)[0].getAsObject()->getArray("candidates");
    const auto bits = reply->getInteger("fixed_register_bits");
    if (!check(candidates && !candidates->empty() && bits, "mixed-width target candidates")) continue;
    check(candidates->back().getAsObject()->getInteger("vf") == *bits / 32,
          "wider memory values may use two vectors at the narrower native width");
    region["split_wider_vectors"] = "true";
    check(status(invoke(mixed, 2), "protocol_error"), "split vector request must be Boolean");
    region.erase("split_wider_vectors");
    answer = invoke(mixed);
    reply = answer.getAsObject();
    rows = reply ? reply->getArray("regions") : nullptr;
    if (!check(rows && rows->size() == 1 && status((*rows)[0], "plan"), "ordinary mixed-width plan accepted")) continue;
    candidates = (*rows)[0].getAsObject()->getArray("candidates");
    check(candidates && !candidates->empty() && candidates->back().getAsObject()->getInteger("vf") == *bits / 64,
          "ordinary planning caps packets at the widest operation");
  }
  ++cases;
  const auto m1 = probe("aarch64-apple-macosx14.0.0", {"-mcpu=apple-m1"});
  auto grouped = request(m1);
  auto &group = *(*grouped.getArray("regions"))[0].getAsObject();
  group["ops"] = Array{op(1, "affine_store_pair"), op(2, "affine_store")};
  auto groupedResult = invoke(grouped);
  const auto *groupedReply = groupedResult.getAsObject();
  const auto *groupedRows = groupedReply ? groupedReply->getArray("regions") : nullptr;
  if (check(groupedRows && groupedRows->size() == 1 && status((*groupedRows)[0], "plan"),
            "adjacent float stores have a target cost plan")) {
    const auto *groupedPlan = (*groupedRows)[0].getAsObject();
    const auto *width = groupedPlan->getObject("vf");
    check(width && width->getInteger("minimum_lanes") == 2,
          "two-lane native shuffles are cheaper per row than four-lane subvector shuffles");
    group["ops"] = Array{op(1, "affine_store"), op(2, "affine_store"), op(3, "affine_store")};
    auto separate = invoke(grouped);
    const auto *separateRows = separate.getAsObject()->getArray("regions");
    check(separateRows && separateRows->size() == 1 &&
          (*separateRows)[0].getAsObject()->getObject("scalar_cost") &&
          *(*separateRows)[0].getAsObject()->getObject("scalar_cost") == *groupedPlan->getObject("scalar_cost"),
          "the scalar reference still costs both stores");
  }
  outs() << "Native protocol cases=" << cases << " failures=" << failed << '\n';
  return failed ? 1 : 0;
}
