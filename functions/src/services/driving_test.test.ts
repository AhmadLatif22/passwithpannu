import { Firestore, Timestamp } from 'firebase-admin/firestore';
import { DateTime } from 'luxon';
import { drivingTestReminder, drivingTestWindow } from './driving_test';
import { readSchedule } from './schedule';

const zone = 'Europe/London';
const date = '2026-11-02';
const at = (time: string) => DateTime.fromISO(`${date}T${time}`, { zone }).toJSDate();

function fakeFirestore(tests: Array<{ status: string; testAt: Date }>): Firestore {
  const docs = tests.map((t) => ({
    id: 't',
    get: (f: string) => ({ status: t.status, testAt: Timestamp.fromDate(t.testAt) } as Record<string, unknown>)[f],
  }));
  return {
    collection(name: string) {
      return { where: () => ({ get: async () => ({ docs: name === 'drivingTests' ? docs : [] }) }) };
    },
  } as unknown as Firestore;
}

describe('driving test diary block', () => {
  test('10:00 test blocks 09:00 to 11:30 (2 h 30 min from pickup)', () => {
    const w = drivingTestWindow(at('10:00'));
    expect(w.start.getTime()).toBe(at('09:00').getTime());
    expect(w.end.getTime()).toBe(at('11:30').getTime());
  });

  test('scheduled tests become blocks; cancelled tests do not', async () => {
    const diary = await readSchedule(
      fakeFirestore([
        { status: 'scheduled', testAt: at('10:00') },
        { status: 'cancelled', testAt: at('14:00') },
      ]),
      null,
      date,
      zone,
    );
    expect(diary.blocks).toHaveLength(1);
    expect(diary.blocks[0].start.getTime()).toBe(at('09:00').getTime());
    expect(diary.blocks[0].end.getTime()).toBe(at('11:30').getTime());
  });

  test('a test early next morning still blocks the end of this day', async () => {
    const next = DateTime.fromISO('2026-11-03T00:30', { zone }).toJSDate(); // pickup 23:30 today
    const diary = await readSchedule(fakeFirestore([{ status: 'scheduled', testAt: next }]), null, date, zone);
    expect(diary.blocks).toHaveLength(1);
  });
});

describe('driving test reminder wording', () => {
  test('matches the client-approved message, pickup one hour before', () => {
    const m = drivingTestReminder({
      name: 'Harbir',
      testAtMs: at('10:00').getTime(),
      testCentre: 'Derby Driving Test Centre',
      when: 'tomorrow',
    });
    expect(m.body).toBe(
      'Hi Harbir,\n\n' +
        'This is a reminder that your driving test is tomorrow at 10:00 AM at Derby Driving Test Centre.\n\n' +
        'Your instructor will collect you one hour before your test, at 9:00 AM.\n\n' +
        'Please make sure you bring your provisional driving licence with you, as you will need it for your driving test.\n\n' +
        'Good luck with your test!\n\n' +
        'Pass with Pannu',
    );
  });
});