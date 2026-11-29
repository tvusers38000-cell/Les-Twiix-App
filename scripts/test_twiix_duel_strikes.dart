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

  for (final style in DuelStrike.values) {
    for (var stage = 0; stage <= 8; stage++) {
      for (final charge in [0.0, style.center, 1.0]) {
        for (final target in [true, false]) {
          for (final covered in [true, false]) {
            final result = style.resolve(
              charge: charge,
              stage: stage,
              onTarget: target,
              covered: covered,
            );
            if (style == DuelStrike.superShot) {
              expect(
                result == DuelStrikeResult.goal,
                'The super strike is guaranteed.',
              );
            } else if (charge != style.center || !target) {
              expect(
                result == DuelStrikeResult.miss,
                'A bad timing or aim goes out.',
              );
            } else {
              expect(
                result ==
                    (covered ? DuelStrikeResult.save : DuelStrikeResult.goal),
                'A good ordinary strike still faces the goalkeeper.',
              );
            }
          }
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
