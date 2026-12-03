// Probe: verify the Riverpod 2.x AsyncNotifierProvider.family API contract.
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ProbeState {
  final int n;
  const ProbeState(this.n);
}

final probeProvider =
    AsyncNotifierProvider.family<ProbeNotifier, ProbeState, String>(
        ProbeNotifier.new);

class ProbeNotifier extends FamilyAsyncNotifier<ProbeState, String> {
  @override
  Future<ProbeState> build(String arg) async => ProbeState(0);

  void bump() {
    final cur = state.valueOrNull;
    if (cur == null) return;
    state = AsyncData(ProbeState(cur.n + 1));
  }
}

void main() {
  // The state must expose AsyncValue semantics (.when / valueOrNull).
  final AsyncValue<ProbeState> v = const AsyncData(ProbeState(1));
  print(v.valueOrNull?.n);
}
