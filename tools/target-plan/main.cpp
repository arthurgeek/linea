// Cost-only proposal: semantic region legality belongs to the verified MIR producer.
#include "llvm/Analysis/TargetTransformInfo.h"
#include "llvm/Config/llvm-config.h"
#include "llvm/IR/Constants.h"
#include "llvm/IR/Function.h"
#include "llvm/IR/Intrinsics.h"
#include "llvm/IR/LLVMContext.h"
#include "llvm/IR/Module.h"
#include "llvm/MC/MCSubtargetInfo.h"
#include "llvm/MC/TargetRegistry.h"
#include "llvm/Support/JSON.h"
#include "llvm/Support/MemoryBuffer.h"
#include "llvm/Support/SHA256.h"
#include "llvm/Support/TargetSelect.h"
#include "llvm/Support/raw_ostream.h"
#include "llvm/Support/FormatVariadic.h"
#include "llvm/ADT/StringExtras.h"
#include "llvm/Target/TargetMachine.h"
#include <algorithm>
#include <cstdlib>
#include <limits>
#include <set>
#include <string>
#include <vector>

#ifndef LINEA_TARGET_PLAN_BUILD_ID
#define LINEA_TARGET_PLAN_BUILD_ID "unidentified-development-build"
#endif
using namespace llvm;
using Object = json::Object;
using Array = json::Array;
static constexpr int WireProtocol = 3;

[[noreturn]] static void fail(StringRef status, StringRef reason, int code) {
  outs() << formatv("{0}\n", json::Value(Object{{"protocol", WireProtocol}, {"status", status}, {"reason", reason}}));
  std::exit(code);
}
static void require(bool condition, StringRef reason) {
  if (!condition) fail("protocol_error", reason, 2);
}
static void keys(const Object &o, std::initializer_list<StringRef> allowed) {
  for (const auto &kv : o) {
    bool known = false;
    for (auto k : allowed) known |= StringRef(kv.first) == k;
    require(known, "unknown_field");
  }
}
static StringRef string(const Object &o, StringRef key) {
  auto s = o.getString(key);
  require(s.has_value(), "missing_or_nonstring_field");
  return *s;
}
static uint32_t id(const Object &o, StringRef key) {
  auto n = o.getInteger(key);
  require(n && *n >= 0 && uint64_t(*n) <= UINT32_MAX, "invalid_unsigned_id");
  return uint32_t(*n);
}
struct Op { uint32_t id; std::string name; bool fp; unsigned bits; unsigned sourceBits = 0; unsigned alignment = 1; };
struct Region {
  uint32_t id;
  uint64_t count;
  bool splitWiderVectors = false;
  unsigned widest = 0;
  unsigned narrowestMemory = std::numeric_limits<unsigned>::max();
  std::vector<Op> ops;

  unsigned packetElementBits() const {
    if (!splitWiderVectors) return widest;
    return std::max(widest / 2, std::min(widest, narrowestMemory));
  }
};
struct Cost {
  bool valid = true;
  int64_t value = 0;
  void add(InstructionCost c) {
    // LLVM21 getValue asserts validity; invalid costs are data, not crashes.
    if (!c.isValid()) { valid = false; return; }
    auto n = c.getValue();
    if (n < 0 || n > std::numeric_limits<int64_t>::max() - value) valid = false;
    else value += n;
  }
  Object json() const {
    if (!valid) return Object{{"status", "invalid"}};
    return Object{{"status", "valid"}, {"value", value}};
  }
};
static unsigned castOpcode(StringRef op) {
  if (op == "float_extend") return Instruction::FPExt;
  if (op == "float_truncate") return Instruction::FPTrunc;
  if (op == "sitofp") return Instruction::SIToFP;
  if (op == "uitofp") return Instruction::UIToFP;
  if (op == "fptosi") return Instruction::FPToSI;
  if (op == "fptoui") return Instruction::FPToUI;
  return 0;
}
static bool floatToInteger(unsigned opcode) {
  return opcode == Instruction::FPToSI || opcode == Instruction::FPToUI;
}
static bool integerBits(unsigned bits) {
  return bits == 8 || bits == 16 || bits == 32 || bits == 64;
}
static Type *numericType(LLVMContext &ctx, bool fp, unsigned bits, unsigned lanes) {
  Type *scalar = fp ? (bits == 32 ? Type::getFloatTy(ctx) : Type::getDoubleTy(ctx)) : Type::getIntNTy(ctx, bits);
  return lanes == 1 ? scalar : FixedVectorType::get(scalar, lanes);
}
static CmpInst::Predicate integerPredicate(StringRef op) {
  if (op == "eq") return CmpInst::ICMP_EQ;
  if (op == "ne") return CmpInst::ICMP_NE;
  if (op == "lt" || op == "slt") return CmpInst::ICMP_SLT;
  if (op == "sle") return CmpInst::ICMP_SLE;
  if (op == "sgt") return CmpInst::ICMP_SGT;
  if (op == "sge") return CmpInst::ICMP_SGE;
  if (op == "ult") return CmpInst::ICMP_ULT;
  if (op == "ule") return CmpInst::ICMP_ULE;
  if (op == "ugt") return CmpInst::ICMP_UGT;
  if (op == "uge") return CmpInst::ICMP_UGE;
  return CmpInst::BAD_ICMP_PREDICATE;
}
static bool affineMemory(StringRef op) {
  return op == "affine_load" || op == "affine_store" || op == "affine_store_pair";
}
static bool irregularMemory(StringRef op) {
  return op == "gather" || op == "scatter" || affineMemory(op);
}
static bool memory(StringRef op) {
  return op == "load" || op == "store" || irregularMemory(op);
}
static bool supported(StringRef op, bool fp) {
  if (!fp && integerPredicate(op) != CmpInst::BAD_ICMP_PREDICATE) return true;
  if (const auto opcode = castOpcode(op)) return fp != floatToInteger(opcode);
  if (memory(op) || op == "broadcast" || op == "eq" || op == "lt" || op == "select") return true;
  if (op == "add" || op == "sub" || op == "mul") return true;
  if (!fp && (op == "and" || op == "or" || op == "xor" || op == "shl" || op == "lshr" || op == "sdiv" || op == "udiv" || op == "srem" || op == "urem")) return true;
  return fp && (op == "div" || op == "neg" || op == "ne" || op == "le" || op == "gt" || op == "ge" || op == "uno");
}
static bool preferScalarAffine(const Region &r, unsigned lanes, LLVMContext &ctx, const TargetTransformInfo &tti) {
  bool hasAffine = false;
  for (const auto &op : r.ops) {
    if (!affineMemory(op.name)) continue;
    hasAffine = true;
    auto *ty = numericType(ctx, op.fp, op.bits, lanes);
    const Align alignment(op.alignment);
    const bool legal = op.name == "affine_load" ? tti.isLegalMaskedGather(ty, alignment)
                                               : tti.isLegalMaskedScatter(ty, alignment);
    if (legal) return false;
  }
  return hasAffine;
}

static Cost cost(const Region &r, unsigned lanes, LLVMContext &ctx, const TargetTransformInfo &tti,
                 bool scalarAffine = false) {
  Type *predicate = Type::getInt1Ty(ctx);
  if (lanes != 1) predicate = FixedVectorType::get(predicate, lanes);
  Cost result;
  for (const auto &op : r.ops) {
    Type *ty = numericType(ctx, op.fp, op.bits, lanes);
    InstructionCost c;
    if (const unsigned opcode = castOpcode(op.name)) {
      const bool fromFloat = opcode == Instruction::FPExt || opcode == Instruction::FPTrunc || floatToInteger(opcode);
      c = tti.getCastInstrCost(opcode, ty, numericType(ctx, fromFloat, op.sourceBits, lanes),
                               TargetTransformInfo::CastContextHint::None, TargetTransformInfo::TCK_RecipThroughput);
    } else if (op.name == "load" || op.name == "store") {
      c = tti.getMemoryOpCost(op.name == "load" ? Instruction::Load : Instruction::Store, ty, Align(op.alignment), 0, TargetTransformInfo::TCK_RecipThroughput);
    } else if (irregularMemory(op.name)) {
      const bool load = op.name == "gather" || op.name == "affine_load";
      const unsigned opcode = load ? Instruction::Load : Instruction::Store;
      const bool pair = op.name == "affine_store_pair";
      if (scalarAffine && pair) {
        auto *packet = cast<VectorType>(ty);
        auto *row = cast<VectorType>(numericType(ctx, op.fp, op.bits, 2));
        c = tti.getMemoryOpCost(Instruction::Store, row, Align(op.alignment), 0,
                                TargetTransformInfo::TCK_RecipThroughput) * lanes;
        for (unsigned lane = 0; lane < lanes; ++lane) {
          const int mask[] = {int(lane), int(lane + lanes)};
          c += tti.getShuffleCost(TargetTransformInfo::SK_PermuteTwoSrc, row, packet, mask);
        }
      } else if (scalarAffine && affineMemory(op.name)) {
        c = tti.getMemoryOpCost(opcode, numericType(ctx, op.fp, op.bits, 1), Align(op.alignment), 0,
                                TargetTransformInfo::TCK_RecipThroughput) * lanes;
        const unsigned laneOp = load ? Instruction::InsertElement : Instruction::ExtractElement;
        for (unsigned lane = 0; lane < lanes; ++lane)
          c += tti.getVectorInstrCost(laneOp, ty, TargetTransformInfo::TCK_RecipThroughput, lane);
      } else c = lanes == 1
        ? tti.getMemoryOpCost(opcode, ty, Align(op.alignment), 0, TargetTransformInfo::TCK_RecipThroughput)
        : tti.getGatherScatterOpCost(opcode, ty,
            UndefValue::get(FixedVectorType::get(PointerType::get(ctx, 0), lanes)), true, Align(op.alignment));
      if (pair && !scalarAffine) c *= 2;
    } else if (op.name == "broadcast") {
      c = lanes == 1 ? InstructionCost(0) : tti.getShuffleCost(TargetTransformInfo::SK_Broadcast, cast<VectorType>(ty), cast<VectorType>(ty));
    } else if ((!op.fp && integerPredicate(op.name) != CmpInst::BAD_ICMP_PREDICATE) || op.name == "eq" || op.name == "ne" || op.name == "lt" || op.name == "le" || op.name == "gt" || op.name == "ge" || op.name == "uno" || op.name == "select") {
      const bool fp = op.fp;
      const unsigned opcode = op.name == "select" ? Instruction::Select : fp ? Instruction::FCmp : Instruction::ICmp;
      const auto pred = fp ? (op.name == "eq" ? CmpInst::FCMP_OEQ : op.name == "ne" ? CmpInst::FCMP_UNE : op.name == "le" ? CmpInst::FCMP_OLE : op.name == "gt" ? CmpInst::FCMP_OGT : op.name == "ge" ? CmpInst::FCMP_OGE : op.name == "uno" ? CmpInst::FCMP_UNO : CmpInst::FCMP_OLT) : integerPredicate(op.name);
      c = tti.getCmpSelInstrCost(opcode, ty, predicate, pred, TargetTransformInfo::TCK_RecipThroughput);
    } else {
      unsigned opcode = op.name == "add" ? Instruction::Add : op.name == "sub" ? Instruction::Sub : Instruction::Mul;
      if (op.fp) opcode = op.name == "add" ? Instruction::FAdd : op.name == "sub" ? Instruction::FSub : op.name == "mul" ? Instruction::FMul : op.name == "neg" ? Instruction::FNeg : Instruction::FDiv;
      else if (op.name == "and") opcode = Instruction::And;
      else if (op.name == "or") opcode = Instruction::Or;
      else if (op.name == "xor") opcode = Instruction::Xor;
      else if (op.name == "shl") opcode = Instruction::Shl;
      else if (op.name == "lshr") opcode = Instruction::LShr;
      else if (op.name == "sdiv") opcode = Instruction::SDiv;
      else if (op.name == "udiv") opcode = Instruction::UDiv;
      else if (op.name == "srem") opcode = Instruction::SRem;
      else if (op.name == "urem") opcode = Instruction::URem;
      c = tti.getArithmeticInstrCost(opcode, ty, TargetTransformInfo::TCK_RecipThroughput);
    }
    result.add(c);
  }
  return result;
}
// An unsigned maximum and a bitwise OR both vanish precisely when every
// lane is zero. Compare their target costs for the actual mask shape.
static bool preferMaximumReduction(unsigned lanes, unsigned bits, LLVMContext &ctx,
                                   const TargetTransformInfo &tti) {
  auto *ty = FixedVectorType::get(IntegerType::get(ctx, bits), lanes);
  const auto bitwise = tti.getArithmeticReductionCost(Instruction::Or, ty, std::nullopt);
  const auto maximum = tti.getMinMaxReductionCost(Intrinsic::vector_reduce_umax, ty);
  return bitwise.isValid() && maximum.isValid() && maximum < bitwise;
}
int main() {
  auto buffer = MemoryBuffer::getSTDIN();
  if (!buffer) fail("tool_error", "stdin_read_failed", 4);
  auto parsed = json::parse((*buffer)->getBuffer());
  if (!parsed) { consumeError(parsed.takeError()); fail("protocol_error", "invalid_json", 2); }
  auto *q = parsed->getAsObject();
  require(q != nullptr, "expected_object");
  keys(*q, {"protocol", "policy", "request_digest", "target", "regions"});
  require(q->getInteger("protocol") == WireProtocol && q->getInteger("policy") == 1, "unsupported_version");
  const auto digest = string(*q, "request_digest").str();
  require(!digest.empty(), "empty_request_digest");
  const auto *target = q->getObject("target");
  require(target != nullptr, "missing_target");
  keys(*target, {"triple", "layout", "cpu", "features"});
  const auto triple = string(*target, "triple").str();
  const auto layout = string(*target, "layout").str();
  require(!triple.empty() && !layout.empty(), "empty_target");
  auto optionalString = [&](StringRef key) {
    const auto *v = target->get(key);
    require(v != nullptr, "missing_target_optional_field");
    require(v->kind() == json::Value::Null || v->getAsString().has_value(), "invalid_target_optional_field");
    return v->getAsString() ? v->getAsString()->str() : std::string();
  };
  const auto cpu = optionalString("cpu"), features = optionalString("features");
  const auto *rs = q->getArray("regions");
  require(rs != nullptr, "missing_regions");
  std::vector<Region> regions;
  std::set<uint32_t> regionIDs;
  for (const auto &item : *rs) {
    const auto *r = item.getAsObject();
    require(r != nullptr, "invalid_region"); keys(*r, {"id", "count", "ops", "split_wider_vectors"});
    Region region; region.id = id(*r, "id");
    if (const auto *split = r->get("split_wider_vectors")) {
      require(split->getAsBoolean().has_value(), "invalid_split_wider_vectors");
      region.splitWiderVectors = *split->getAsBoolean();
    }
    const auto *count = r->get("count");
    require(count && count->getAsUINT64(), "invalid_unsigned_count");
    region.count = *count->getAsUINT64();
    require(regionIDs.insert(region.id).second, "duplicate_region_id");
    const auto *ops = r->getArray("ops");
    require(ops && !ops->empty(), "empty_or_missing_operations");
    std::set<uint32_t> opIDs;
    for (const auto &itemOp : *ops) {
      const auto *o = itemOp.getAsObject();
      require(o != nullptr, "invalid_operation"); keys(*o, {"id", "op", "kind", "bits", "source_bits", "alignment", "deps"});
      Op op; op.id = id(*o, "id"); op.name = string(*o, "op").str();
      const auto kind = string(*o, "kind");
      op.fp = kind == "float";
      op.bits = id(*o, "bits");
      require((op.fp && (op.bits == 32 || op.bits == 64)) || (kind == "integer" && (op.bits == 1 || integerBits(op.bits))), "unsupported_protocol_type");
      require(op.name != "affine_store_pair" || op.fp, "invalid_affine_store_pair_type");
      if (const unsigned opcode = castOpcode(op.name)) {
        op.sourceBits = id(*o, "source_bits");
        const bool valid = floatToInteger(opcode)
                         ? !op.fp && integerBits(op.bits) && (op.sourceBits == 32 || op.sourceBits == 64)
                         : op.fp && (opcode == Instruction::FPExt ? op.sourceBits == 32 && op.bits == 64
                         : opcode == Instruction::FPTrunc ? op.sourceBits == 64 && op.bits == 32
                         : integerBits(op.sourceBits));
        require(valid, "invalid_cast_shape");
      } else require(o->get("source_bits") == nullptr, "source_width_on_noncast_operation");
      region.widest = std::max({region.widest, op.bits, op.sourceBits});
      if (op.name == "load" || op.name == "store")
        region.narrowestMemory = std::min(region.narrowestMemory, op.bits);
      const auto *deps = o->getArray("deps"); require(deps != nullptr, "missing_dependencies");
      for (const auto &d : *deps) {
        auto n = d.getAsInteger(); require(n && *n >= 0 && uint64_t(*n) <= UINT32_MAX && opIDs.count(uint32_t(*n)), "dependency_not_preceding_operation");
      }
      require(opIDs.insert(op.id).second, "duplicate_operation_id");
      if (memory(op.name)) {
        op.alignment = id(*o, "alignment"); require(op.alignment && !(op.alignment & (op.alignment - 1)), "invalid_alignment");
      } else require(o->get("alignment") == nullptr, "alignment_on_nonmemory_operation");
      region.ops.push_back(std::move(op));
    }
    regions.push_back(std::move(region));
  }
  InitializeAllTargetInfos(); InitializeAllTargets(); InitializeAllTargetMCs();
  std::string lookupError;
  const auto *backend = TargetRegistry::lookupTarget(triple, lookupError);
  if (!backend) fail("target_error", "unknown_target_triple", 3);
  std::unique_ptr<MCSubtargetInfo> info(backend->createMCSubtargetInfo(triple, "", ""));
  if (!info || (!cpu.empty() && !info->isCPUStringValid(cpu))) fail("target_error", "unknown_target_cpu", 3);
  SmallVector<StringRef> featureParts; StringRef(features).split(featureParts, ',', -1, false);
  for (auto feature : featureParts) {
    bool found = false;
    if (feature.size() > 1 && (feature.front() == '+' || feature.front() == '-'))
      for (const auto &known : info->getAllProcessorFeatures()) found |= feature.drop_front() == known.Key;
    if (!found) fail("target_error", "unknown_target_feature", 3);
  }
  TargetOptions options;
  std::unique_ptr<TargetMachine> tm(backend->createTargetMachine(Triple(triple), cpu, features, options, std::nullopt));
  if (!tm) fail("target_error", "target_machine_unavailable", 3);
  auto suppliedLayout = DataLayout::parse(layout);
  if (!suppliedLayout) { consumeError(suppliedLayout.takeError()); fail("target_error", "invalid_data_layout", 3); }
  if (*suppliedLayout != tm->createDataLayout()) fail("target_error", "data_layout_mismatch", 3);
  LLVMContext ctx; Module module("cost-query", ctx); module.setTargetTriple(Triple(triple)); module.setDataLayout(*suppliedLayout);
  auto *f = Function::Create(FunctionType::get(Type::getVoidTy(ctx), false), GlobalValue::ExternalLinkage, "query", module);
  if (!cpu.empty()) f->addFnAttr("target-cpu", cpu);
  if (!features.empty()) f->addFnAttr("target-features", features);
  const auto tti = tm->getTargetTransformInfo(*f);
  const auto registerBits = tti.getRegisterBitWidth(TargetTransformInfo::RGK_FixedWidthVector);
  SHA256 hash;
  for (StringRef key : {"triple", "layout", "cpu", "features"}) {
    auto value = target->getString(key);
    hash.update(value ? "S" : "N");
    if (value) { hash.update(std::to_string(value->size())); hash.update(":"); hash.update(*value); }
  }
  const auto identity = toHex(hash.final(), true);
  Array plans;
  for (const auto &r : regions) {
    Object output{{"id", r.id}};
    const Op *unsupported = nullptr;
    for (const auto &op : r.ops) if (!supported(op.name, op.fp)) { unsupported = &op; break; }
    if (unsupported) {
      output["status"] = "refused"; output["reason"] = "unsupported_operation"; output["operation_id"] = unsupported->id;
    } else {
      Array candidates; Cost best; unsigned bestVF = 0;
      const auto cap = std::min<uint64_t>(registerBits.getKnownMinValue() / r.packetElementBits(), r.count);
      for (unsigned vf = 2; vf <= cap; vf *= 2) {
        const bool scalarAffine = preferScalarAffine(r, vf, ctx, tti);
        auto c = cost(r, vf, ctx, tti, scalarAffine);
        candidates.push_back(Object{{"vf", vf}, {"vector_cost", c.json()}, {"scalar_affine", scalarAffine},
                                    {"max_interleave", tti.getMaxInterleaveFactor(ElementCount::getFixed(vf))},
                                    {"prefer_umax_i32", preferMaximumReduction(vf, 32, ctx, tti)},
                                    {"prefer_umax_i64", preferMaximumReduction(vf, 64, ctx, tti)}});
        if (c.valid && (!bestVF || (__int128(c.value) * bestVF < __int128(best.value) * vf))) { best = c; bestVF = vf; }
        if (vf > std::numeric_limits<unsigned>::max() / 2) break;
      }
      output["candidates"] = std::move(candidates);
      if (!bestVF) { output["status"] = "refused"; output["reason"] = cap < 2 ? "no_fixed_vector_candidate" : "invalid_vector_costs"; }
      else {
        output["status"] = "plan"; output["vf"] = Object{{"minimum_lanes", bestVF}, {"scalable", false}};
        output["if"] = 1; output["tail"] = "scalar_cleanup"; output["cost_model"] = "throughput_only_if1";
        output["scalar_cost"] = cost(r, 1, ctx, tti).json(); output["vector_cost"] = best.json();
        output["latency_cost"] = Object{{"status", "unknown"}, {"reason", "not_modeled_in_v1"}};
        output["register_pressure"] = Object{{"status", "unknown"}, {"reason", "not_modeled_in_v1"}};
        output["interleave_reason"] = "latency_and_register_pressure_unavailable";
        output["legalization"] = "target_backend_not_certified_by_cost_query";
      }
    }
    plans.push_back(std::move(output));
  }
  Object echoedTarget{{"triple", triple}, {"layout", layout}, {"cpu", cpu.empty() && !target->getString("cpu") ? json::Value(nullptr) : json::Value(cpu)}, {"features", features.empty() && !target->getString("features") ? json::Value(nullptr) : json::Value(features)}};
  outs() << formatv("{0}\n", json::Value(Object{{"protocol", WireProtocol}, {"policy", 1}, {"status", "ok"}, {"request_digest", digest}, {"target", std::move(echoedTarget)}, {"target_identity", identity}, {"helper_build_id", LINEA_TARGET_PLAN_BUILD_ID}, {"llvm_version", LLVM_VERSION_STRING}, {"semantic_legality_certified", false}, {"fixed_register_bits", registerBits.getKnownMinValue()}, {"regions", std::move(plans)}}));
  return 0;
}
