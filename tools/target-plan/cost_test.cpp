// Actual LLVM cost states, independent of a particular target returning invalid.
#define main target_plan_protocol_main
#include "main.cpp"
#undef main
int main() {
  Cost invalid; invalid.add(InstructionCost::getInvalid());
  if (invalid.valid) return 1;
  Cost zero; zero.add(InstructionCost(0));
  if (!zero.valid || zero.value != 0) return 2;
  Cost overflow; overflow.add(InstructionCost(std::numeric_limits<int64_t>::max()));
  overflow.add(InstructionCost(1));
  if (overflow.valid) return 3;
  outs() << "Native cost cases=3 failures=0\n";
  return 0;
}
