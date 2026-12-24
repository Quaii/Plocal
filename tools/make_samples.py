"""Builds the sample recordings: spoken audio plus transcripts with real timestamps."""
import json, os, subprocess, sys, tempfile, wave
from concurrent.futures import ThreadPoolExecutor

OUT = sys.argv[1]
RATE = 22050
VOICES = {"Speaker 1": "Samantha", "Speaker 2": "Daniel"}
SAMPLES = [
 dict(id="sample-standup", title="Product standup", folder="Work", daysAgo=0, hour=9, onRecorder=False,
  summary="The import screen is finished and the search fix is in review. The release moves to Thursday so there is time to test long recordings.",
  points=["Import screen is done", "Search fix is waiting for review", "Release moves from Tuesday to Thursday"],
  tasks=["Review the search fix", "Test a two hour recording", "Tell support about the new release date"],
  lines=[("Speaker 1","Morning. The import screen is finished, I merged it last night."),
         ("Speaker 2","Great. My search fix is ready too, it just needs a review."),
         ("Speaker 1","I can review it today. Are we still releasing on Tuesday?"),
         ("Speaker 2","I would rather move it to Thursday. We have not tested a two hour recording yet."),
         ("Speaker 1","Agreed, Thursday then. I will tell support about the new date.")]),
 dict(id="sample-dentist", title="Call with the dentist", folder="Personal", daysAgo=1, hour=14, onRecorder=False,
  summary="The check-up is booked for the ninth of January at half past eight. Bring the insurance card.",
  points=["Check-up on 9 January at 8:30", "Bring the insurance card"],
  tasks=["Put the insurance card in the bag"],
  lines=[("Speaker 2","Good afternoon, dental practice, how can I help?"),
         ("Speaker 1","Hi, I would like to book a check-up in January."),
         ("Speaker 2","The ninth of January at half past eight is free."),
         ("Speaker 1","That works for me."),
         ("Speaker 2","Lovely. Please bring your insurance card.")]),
 dict(id="sample-idea", title="Idea for the garden shed", folder="Personal", daysAgo=0, hour=12, onRecorder=True,
  summary="Use the shed as a small workshop. Measure the back wall first, then ask about power.",
  points=["Workbench along the back wall", "Needs a power line"],
  tasks=["Measure the back wall", "Ask an electrician about a power line"],
  lines=[("Speaker 1","Note to self. The garden shed could be a small workshop."),
         ("Speaker 1","A workbench would fit along the back wall, but I need to measure it."),
         ("Speaker 1","It also needs a power line, so ask an electrician.")]),
 dict(id="sample-budget", title="Budget review", folder="Work", daysAgo=0, hour=16, onRecorder=True,
  summary="Hosting costs went up by twelve percent. The team will remove unused servers before asking for more budget.",
  points=["Hosting is up twelve percent", "Remove unused servers first", "Next review in two weeks"],
  tasks=["List the unused servers", "Schedule the next budget review"],
  lines=[("Speaker 2","Hosting costs went up by twelve percent this quarter."),
         ("Speaker 1","Before we ask for more budget, let us remove the servers nobody uses."),
         ("Speaker 2","I will make a list. Shall we meet again in two weeks?"),
         ("Speaker 1","Yes, please put it in the calendar.")]),
]

def speak(args):
    path, voice, text = args
    subprocess.run(["say","-v",voice,"-o",path,f"--data-format=LEI16@{RATE}",text], check=True)

with tempfile.TemporaryDirectory() as tmp:
    jobs = [(f"{tmp}/{s['id']}-{i}.wav", VOICES[w], t) for s in SAMPLES for i,(w,t) in enumerate(s["lines"])]
    with ThreadPoolExecutor(4) as pool: list(pool.map(speak, jobs))
    meta = []
    for s in SAMPLES:
        gap, audio, at, segments = b"\0\0"*int(RATE*0.45), b"", 0.0, []
        for i,(who,text) in enumerate(s["lines"]):
            with wave.open(f"{tmp}/{s['id']}-{i}.wav") as w: data = w.readframes(w.getnframes())
            length = len(data)/2/RATE
            segments.append(dict(start=round(at,2), end=round(at+length,2), speaker=who, text=text))
            audio += data+gap; at += length+0.45
        with wave.open(f"{tmp}/{s['id']}.wav","wb") as w:
            w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE); w.writeframes(audio)
        subprocess.run(["afconvert","-f","m4af","-d","aac",f"{tmp}/{s['id']}.wav",f"{OUT}/{s['id']}.m4a"], check=True)
        meta.append({**{k:v for k,v in s.items() if k!="lines"}, "duration":round(at,2), "segments":segments})
json.dump(meta, open(f"{OUT}/samples.json","w"), indent=1)
