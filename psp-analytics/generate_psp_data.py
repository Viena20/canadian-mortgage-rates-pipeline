"""Makes up 1,230 fake PSP patients so the metric layer has something to chew on.

Flow per patient: enrollment -> benefits check -> copay decision -> first
fill -> monthly refills -> maybe discontinuation. Parameters are guesses
informed by how these programs generally run, not by anyone's real data.
Seeded, so re-running gives the same patients. The adherence_segment_true
column is the generator's hidden label; models must never read it, it only
exists so I can check whether my risk score finds the right people.
"""
import csv, random
from datetime import date, timedelta
from pathlib import Path

rng = random.Random(20261207)
OUT = Path(__file__).parent / "data"
OUT.mkdir(parents=True, exist_ok=True)

PROGRAMS = [
    # program_id, therapy_area, monthly_cost_cad, copay_cap_cad
    ("PSP-ONC", "Oncology (specialty)", 4200, 900),
    ("PSP-IMM", "Immunology (specialty)", 3100, 700),
    ("PSP-NEU", "Neurology (specialty)", 2600, 600),
]
PROVINCES = ["ON","QC","BC","AB","MB","NS","NB","SK"]
PAYER = ["Private","Public","Mixed"]
CHANNEL = ["HCP referral","Pharmacy referral","Patient self-enroll"]
DISC_REASONS = ["Adverse event","Lack of efficacy","Cost/coverage","Patient choice","Lost to follow-up","Physician decision"]
TOUCH = ["SMS","Email","Nurse call","Case manager call"]

start = date(2025, 1, 1)
END = date(2026, 6, 30)

patients=[]; enrollments=[]; fills=[]; copays=[]; touches=[]; aes=[]
pid=0
for month_i in range(18):
    m_start = date(2025 + (month_i)//12, (month_i)%12 + 1, 1)
    n = rng.randint(55, 80)
    for _ in range(n):
        pid += 1
        patient_id = f"PAT-{pid:05d}"
        prog = rng.choices(PROGRAMS, weights=[0.4,0.35,0.25])[0]
        prov = rng.choices(PROVINCES, weights=[38,23,13,11,4,3,3,5])[0]
        payer = rng.choices(PAYER, weights=[0.55,0.3,0.15])[0]
        channel = rng.choices(CHANNEL, weights=[0.6,0.25,0.15])[0]
        cm = f"CM-{rng.randint(1,14):02d}"
        pharm = f"PH-{rng.randint(1,40):02d}"
        enroll_date = m_start + timedelta(days=rng.randint(0,27))
        if enroll_date > END: continue
        # hidden segment: drives refill behaviour, never exposed to the models
        seg = rng.choices(["adherent","declining","early_drop"], weights=[0.52,0.30,0.18])[0]
        patients.append([patient_id, prog[0], prov, payer, channel, cm, pharm, seg])
        # funnel. copay approval is the big lever on whether therapy starts, on purpose
        bv_days = max(1, int(rng.gauss(4,2)))
        bv_date = enroll_date + timedelta(days=bv_days)
        copay_applied = rng.random() < 0.82
        copay_date = bv_date + timedelta(days=max(1,int(rng.gauss(3,1.5)))) if copay_applied else None
        copay_approved = copay_applied and (rng.random() < 0.88)
        # some patients never start. denied copay makes that much more likely
        p_start = 0.86 if copay_approved else (0.55 if copay_applied else 0.62)
        started = rng.random() < p_start
        first_fill = None
        if started:
            base = copay_date or bv_date
            first_fill = base + timedelta(days=max(1,int(rng.gauss(5,3))))
            if first_fill > END: started=False; first_fill=None
        enrollments.append([patient_id, enroll_date.isoformat(), bv_date.isoformat(),
                            copay_date.isoformat() if copay_date else "",
                            "approved" if copay_approved else ("denied" if copay_applied else "not_applied"),
                            first_fill.isoformat() if first_fill else ""])
        if copay_applied:
            amt = round(min(prog[3], prog[2]*rng.uniform(0.15,0.3)),2) if copay_approved else 0
            copays.append([patient_id, copay_date.isoformat(), "approved" if copay_approved else "denied", amt])
        if not started:
            # keep the row at 8 fields: the header has discontinuation columns
            enrollments[-1] = enrollments[-1] + ["", ""]
            continue
        # 30-day refill cycles. declining patients stretch their gaps over time, that drift is the signal
        cur = first_fill
        disc_date = None; disc_reason=""
        k=0
        while cur <= END:
            k+=1
            fills.append([patient_id, cur.isoformat(), 30, pharm])
            # touchpoints around fills
            for _ in range(rng.randint(1,3)):
                td = cur + timedelta(days=rng.randint(-3,10))
                if td <= END:
                    touches.append([patient_id, td.isoformat(), rng.choice(TOUCH), "completed" if rng.random()<0.9 else "missed"])
            # AE chance per cycle
            if rng.random() < 0.045:
                ae_date = cur + timedelta(days=rng.randint(1,20))
                if ae_date <= END:
                    report_delay_h = max(1,int(rng.gauss(14,10)))
                    aes.append([patient_id, ae_date.isoformat(), report_delay_h, rng.choices(["Mild","Moderate","Severe"],weights=[0.7,0.22,0.08])[0]])
            # next fill gap by segment
            if seg=="adherent": gap = rng.randint(28,34)
            elif seg=="declining": gap = rng.randint(30,45) if k<4 else rng.randint(38,70)
            else: gap = rng.randint(30,40)
            # discontinuation
            p_disc = {"adherent":0.012,"declining":0.05,"early_drop":0.16}[seg]
            if rng.random() < p_disc:
                disc_date = cur + timedelta(days=rng.randint(5,28))
                disc_reason = rng.choices(DISC_REASONS, weights=[0.22,0.18,0.2,0.15,0.15,0.1])[0]
                break
            cur = cur + timedelta(days=gap)
        # store discontinuation on enrollment row via separate list
        enrollments[-1] = enrollments[-1] + [disc_date.isoformat() if disc_date and disc_date<=END else "", disc_reason if disc_date and disc_date<=END else ""]

def write(name, header, rows):
    with open(OUT/name,"w",newline="") as f:
        w=csv.writer(f); w.writerow(header); w.writerows(rows)
    print(name, len(rows))

write("patients.csv", ["patient_id","program_id","province","payer_type","enrollment_channel","case_manager_id","pharmacy_id","adherence_segment_true"], patients)
write("enrollments.csv", ["patient_id","enrollment_date","benefits_verification_date","copay_decision_date","copay_status","first_fill_date","discontinuation_date","discontinuation_reason"], enrollments)
write("fills.csv", ["patient_id","fill_date","days_supply","pharmacy_id"], fills)
write("copay_claims.csv", ["patient_id","decision_date","status","approved_amount_cad"], copays)
write("touchpoints.csv", ["patient_id","touch_date","channel","status"], touches)
write("adverse_events.csv", ["patient_id","event_date","report_delay_hours","severity"], aes)
with open(OUT/"programs.csv","w",newline="") as f:
    w=csv.writer(f); w.writerow(["program_id","therapy_area","monthly_cost_cad","copay_cap_cad"]); w.writerows(PROGRAMS)
print("programs.csv", len(PROGRAMS))
