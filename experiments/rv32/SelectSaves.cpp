#include "llvm/ADT/StringExtras.h"
#include "llvm/IR/IntrinsicInst.h"
#include "llvm/IR/Instructions.h"
#include "llvm/Passes/PassBuilder.h"
#include "llvm/Plugins/PassPlugin.h"

using namespace llvm;

namespace {
// A single direct call with a local argument buffer
// needs a frame even with save helpers. C.SWSP, C.LWSP and C.JR can be
// shorter than a call through t0 followed by a jump to the restore helper.
bool preferInline(const Function &F) {
  if (F.size() != 1)
    return false;

  const AllocaInst *Buffer = nullptr;
  const CallInst *Call = nullptr;
  for (const Instruction &I : F.front()) {
    if (I.isLifetimeStartOrEnd() || isa<ReturnInst>(I))
      continue;
    if (Call)
      return false;
    if (const auto *CI = dyn_cast<CallInst>(&I)) {
      if (!CI->getCalledFunction() || isa<IntrinsicInst>(CI))
        return false;
      Call = CI;
    } else if (const auto *AI = dyn_cast<AllocaInst>(&I)) {
      if (Buffer || !AI->isStaticAlloca() || AI->getAlign() > Align(16))
        return false;
      auto Size = AI->getAllocationSize(F.getDataLayout());
      // A 16-byte aligned frame of at most 256 bytes lets C.SWSP and
      // C.LWSP reach the saved return address at SP + frame size - 4.
      if (!Size || Size->isScalable() || Size->getFixedValue() > 252)
        return false;
      Buffer = AI;
    } else if (!isa<StoreInst, GetElementPtrInst, CastInst>(I)) {
      return false;
    }
  }
  if (!Call || !Buffer || Call->arg_size() > 8)
    return false;

  // Preserve opportunities to outline matching calls. Distinct constants
  // immediately before the call can prevent such a match.
  if (!llvm::any_of(Call->args(), [Buffer](const Use &U) {
        return U->stripPointerCasts() == Buffer;
      }))
    return false;
  const Function *Callee = Call->getCalledFunction();
  if (Callee->hasOneUse())
    return true;
  const Value *Last = Call->getArgOperand(Call->arg_size() - 1);
  if (Callee->isVarArg() || !isa<ConstantInt>(Last))
    return false;
  for (const User *U : Callee->users()) {
    const auto *Other = dyn_cast<CallBase>(U);
    if (Other && Other != Call && Other->getCalledFunction() == Callee &&
        Other->arg_size() == Call->arg_size() &&
        Other->getArgOperand(Other->arg_size() - 1) == Last)
      return false;
  }
  return true;
}

struct SelectSaves : PassInfoMixin<SelectSaves> {
  PreservedAnalyses run(Module &M, ModuleAnalysisManager &) {
    if (!M.getTargetTriple().isRISCV32())
      return PreservedAnalyses::all();
    bool Changed = false;
    for (Function &F : M) {
      if (F.isDeclaration() || !F.hasMinSize() || F.isVarArg() ||
          F.hasFnAttribute("interrupt") || F.hasFnAttribute(Attribute::Naked))
        continue;
      Attribute Attr = F.getFnAttribute("target-features");
      if (!Attr.isStringAttribute())
        continue;
      SmallVector<StringRef> Features;
      Attr.getValueAsString().split(Features, ',');
      auto Save = llvm::find(Features, "+save-restore");
      if (Save == Features.end() || !llvm::is_contained(Features, "+zca") ||
          llvm::is_contained(Features, "+zcmp") ||
          llvm::is_contained(Features, "+e") || !preferInline(F))
        continue;
      *Save = "-save-restore";
      std::string NewFeatures = join(Features, ",");
      F.addFnAttr("target-features", NewFeatures);
      errs() << "inline saves " << F.getName() << "\n";
      Changed = true;
    }
    return Changed ? PreservedAnalyses::none() : PreservedAnalyses::all();
  }
};
}
extern "C" LLVM_ATTRIBUTE_WEAK PassPluginLibraryInfo llvmGetPassPluginInfo() {
  return {LLVM_PLUGIN_API_VERSION, "SelectSaves", LLVM_VERSION_STRING,
          [](PassBuilder &PB) {
            PB.registerOptimizerLastEPCallback(
                [](ModulePassManager &MPM, OptimizationLevel, ThinOrFullLTOPhase) {
                  MPM.addPass(SelectSaves());
                });
          }};
}
