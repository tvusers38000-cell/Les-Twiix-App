import 'dart:math' as math;

import '../lib/twiix_duel_minigames.dart';
import '../lib/twiix_duel_strikes.dart';

void expect(bool result, String message) {
  if (!result) throw StateError(message);
}

void main() {
  final meter = DuelStrikeProgress();
  meter.score(DuelStrike.normal);
  expect(meter.charge == 0, 'Normal strikes do not charge the super strike.');
  expect(!meter.consume(), 'An uncharged meter cannot be spent.');
  final special = [DuelStrike.power, DuelStrike.panenka, DuelStrike.curl];
  for (var i = 0; i < 5; i++) {
    meter.score(special[i % special.length]);
    expect(meter.ready == (i == 4), 'Exactly five optional goals are needed.');
  }
  meter.score(DuelStrike.curl);
  expect(meter.charge == 5, 'The meter does not overflow.');
  final restored = DuelStrikeProgress()
    ..restore(meter.charge, meter.encodeGoals());
  expect(
    restored.ready && restored.goals(DuelStrike.curl) == 2,
    'Charge and individual style totals survive reopening the Duel.',
  );
  expect(restored.consume(), 'A charged meter can be spent.');
  expect(!restored.consume(), 'It can only be spent once before recharging.');
  restored.score(DuelStrike.superShot);
  expect(
    restored.charge == 0 && restored.goals(DuelStrike.superShot) == 1,
    'The super strike counts toward its outfit but does not recharge itself.',
  );

  testControls();
  for (final style in DuelStrike.values) {
    for (final clean in [true, false]) {
      for (final target in [true, false]) {
        for (final covered in [true, false]) {
          final result = style.resolve(
            clean: clean,
            onTarget: target,
            covered: covered,
          );
          final expected = style == DuelStrike.superShot
              ? DuelStrikeResult.goal
              : !clean || !target
              ? DuelStrikeResult.miss
              : covered
              ? DuelStrikeResult.save
              : DuelStrikeResult.goal;
          expect(result == expected, 'Incorrect shot outcome for $style.');
        }
      }
    }
    expect(
      style.trajectory(0) == (travel: 0.0, bend: 0.0, lift: 0.0),
      'Flight begins at the ball.',
    );
    expect(
      style.trajectory(1) == (travel: 1.0, bend: 0.0, lift: 0.0),
      'Flight ends at the target.',
    );
  }

  expect(
    DuelStrike.panenka.trajectory(0.5).lift >
        DuelStrike.normal.trajectory(0.5).lift,
    'Panenka takes a higher arc.',
  );
  expect(
    DuelStrike.power.flightDuration < DuelStrike.normal.flightDuration,
    'Power arrives before a normal strike.',
  );
  expect(
    DuelStrike.curl.trajectory(0.5, curlDirection: -1).bend ==
        -DuelStrike.curl.trajectory(0.5).bend,
    'Curled strikes bend toward either side.',
  );
  print(
    'Timing, shot outcomes, trajectory and super-strike progression passed.',
  );
}

void testControls() {
  const normal = DuelStrike.normal;
  expect(
    normal.hitsWindow(0.82, 4),
    'Early shots should forgive a small error.',
  );
  expect(
    !normal.hitsWindow(0.82, 24),
    'Strong streaks require more precision.',
  );
  expect(
    !normal.hitsWindow(1, 0),
    'Maximum power is not inside the normal window.',
  );
  expect(duelDifficulty(8) < 0.3, 'Difficulty should rise gradually.');
  expect(
    duelDifficulty(100) == duelDifficulty(duelMaxStage),
    'Difficulty has a floor for player tolerance.',
  );

  final lob = DuelLobChallenge()..start();
  const delayVariation = 0.5;
  lob.advance(0.5);
  expect(
    lob.signal(0, delayVariation) == DuelLobSignal.waiting,
    'Feint is not an instant shot.',
  );
  lob.advance(0.7);
  expect(
    lob.signal(24, delayVariation) == DuelLobSignal.open,
    'The signal still opens on a hard streak.',
  );
  lob.advance(0.4);
  expect(
    lob.signal(0, delayVariation) == DuelLobSignal.open &&
        lob.signal(24, delayVariation) == DuelLobSignal.late,
    'The cue shortens smoothly at later stages.',
  );
  lob.reset();
  expect(!lob.armed, 'Changing target or style cancels the feint.');

  final power = DuelPowerChallenge()..start();
  power.advance(0.35);
  expect(
    !power.hitsWindow(0),
    'Tapping instead of holding undercharges the shot.',
  );
  power.advance(0.85);
  expect(power.hitsWindow(24), 'Releasing near the peak charges a clean shot.');
  power.advance(0.55);
  expect(
    power.overcharged && !power.hitsWindow(0),
    'Keeping the button down can overcharge.',
  );
  power.reset();
  expect(!power.charging, 'Interrupted holds are canceled.');

  final curl = DuelCurlChallenge();
  for (final direction in [-1.0, 1.0]) {
    final gates = curl.gates(direction, 0.65);
    expect(
      !curl.start(gates.last, gates, 0),
      'The route must begin at gate one.',
    );
    expect(
      curl.start(gates.first, gates, 24),
      'Starting on gate one begins a valid trace.',
    );
    curl.move(gates.last, gates, 0);
    expect(!curl.completed, 'A straight shortcut does not clear the gates.');
    curl.start(gates.first, gates, 24);
    for (final gate in gates.skip(1)) {
      // A fast input sample can pass through a checkpoint rather than stop on it.
      curl.move(gate + const math.Point(0.004, 0.024), gates, 24);
    }
    expect(
      curl.completed,
      'Both corner routes can be completed at full difficulty.',
    );
  }
  curl.reset();
  expect(
    !curl.tracing && !curl.completed,
    'A previous curve does not carry into another shot.',
  );
}
