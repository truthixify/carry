import { useEffect, useState } from "react";
import { createRoot } from "react-dom/client";
import { z } from "zod";
import {
  ArrowRight,
  ArrowUpRight,
  BookOpen,
  CalendarDays,
  Check,
  ChevronRight,
  FileText,
  History,
  Laptop,
  Link2,
  NotebookPen,
  PencilLine,
  Play,
  RotateCcw,
  Table2,
  Undo2,
} from "lucide-react";
import { readPosition } from "../lib/carry/evidence";
import { readBrief } from "../lib/carry/brief";
import { Dialog } from "./Dialog";

const snapshot = z.object({
  count: z.number().int().min(1).max(46),
  cited: z.number().int().min(1).max(46),
  note: z.string().max(600),
  revised: z.boolean(),
  labels: z.boolean(),
  monday: z.boolean(),
  mode: z.enum(["survey", "brief"]),
});
type Work = z.infer<typeof snapshot>;
const initial: Work = {
  count: 40,
  cited: 40,
  note: "Ask the field team whether rain affected turnout on the second day.",
  revised: false,
  labels: false,
  monday: false,
  mode: "survey",
};
const stateSchema = z.object({
  work: snapshot,
  events: z.array(z.string().max(150)).max(30),
});
type Session = z.infer<typeof stateSchema>;
const fresh = (): Session => ({ work: { ...initial }, events: [] });
const key = "carry:field-demo:1";
function load() {
  try {
    return stateSchema.parse(JSON.parse(sessionStorage.getItem(key) ?? ""));
  } catch {
    return fresh();
  }
}
function handoff(): Work | false | null {
  if (!location.hash.startsWith("#copy=")) return null;
  const data = location.hash.slice(6);
  history.replaceState(null, "", location.pathname);
  try {
    if (data.length > 9500) return false;
    return snapshot.parse(JSON.parse(decodeURIComponent(data)));
  } catch {
    return false;
  }
}

const csv = (count: number) => [
  ["Submitted", "46"],
  ["Incomplete", String(46 - count)],
  ["Usable responses", String(count)],
];
function readCount(n: number) {
  const result = readPosition(
    {
      kind: "csv",
      locations: [],
      searchable: "",
      headers: ["Response status", "Count"],
      rows: csv(n),
    },
    {
      kind: "cell",
      row: "Usable responses",
      column: "Count",
      key: "Response status",
    },
  );
  if (!result.found) throw Error(result.reason);
  return result.reading;
}
const brief = (revised: boolean) => [
  "Assignment: Write a field report about the river.",
  revised ? "Due Monday, January 11, 2027." : "Due Friday, January 8, 2027.",
  revised
    ? "Label both water samples with the collection time."
    : "Label both water samples.",
];
function due(revised: boolean) {
  const date = readBrief({
    lines: brief(revised),
    minutes: 25,
    today: "2027-01-05",
    outcome: "Finish the field report",
    partial: false,
  }).deadline;
  if (!date) return "Check the brief";
  return new Date(date + "T12:00:00Z").toLocaleDateString("en-US", {
    weekday: "short",
    month: "short",
    day: "numeric",
    timeZone: "UTC",
  });
}
type Panel =
  | "film"
  | "transfer"
  | "activity"
  | "reset"
  | "edit"
  | "counts"
  | "load"
  | "source"
  | null;
const sourceLabel = "Survey responses.csv";
function App() {
  const [session, setSession] = useState(load);
  const [previous, setPrevious] = useState<Session[]>([]);
  const [incoming, receive] = useState(handoff);
  useEffect(() => {
    function onLink() {
      const work = handoff();
      if (work !== null) {
        receive(work);
        setPanel("load");
      }
    }
    window.addEventListener("hashchange", onLink);
    return () => window.removeEventListener("hashchange", onLink);
  }, []);
  const [panel, setPanel] = useState<Panel>(incoming === null ? null : "load");
  const [draft, setDraft] = useState("");
  const [copied, copy] = useState("");
  const [status, say] = useState("");
  const [memoryOnly, limited] = useState(false);
  const w = session.work,
    survey = w.mode === "survey";
  const before = readCount(w.cited),
    now = readCount(w.count);
  const changed = now.value !== before.value;
  const pending = survey ? changed : w.revised && (!w.labels || !w.monday);
  const url =
    panel === "transfer"
      ? location.origin +
        location.pathname +
        "#copy=" +
        encodeURIComponent(JSON.stringify(w))
      : "";
  useEffect(() => {
    try {
      sessionStorage.setItem(key, JSON.stringify(session));
    } catch {
      limited(true);
    }
  }, [session]);
  function open(p: Panel) {
    copy("");
    setPanel(p);
  }
  function close() {
    open(null);
  }
  function save(value: Partial<Work>, message: string) {
    setPrevious((list) => [...list.slice(-18), session]);
    setSession({
      work: { ...w, ...value },
      events: [message, ...session.events].slice(0, 30),
    });
    say(message);
    close();
  }
  function undo() {
    const last = previous.at(-1);
    if (last) {
      setSession(last);
      setPrevious(previous.slice(0, -1));
      say("Undid the last change.");
    }
  }
  function clear(work = initial) {
    setSession({ work: { ...work }, events: [] });
    setPrevious([]);
    say(work === initial ? "Notebook reset." : "Copy opened.");
    close();
  }
  const source = survey ? (
    <>
      <div className="file">
        <Table2 />
        {sourceLabel}
        <span>46 forms</span>
      </div>
      <table>
        <thead>
          <tr>
            <th>Response status</th>
            <th>Count</th>
          </tr>
        </thead>
        <tbody>
          {csv(w.count).map(([name, value], i) => (
            <tr key={name} className={i === 2 ? "selected" : ""}>
              <td>{name}</td>
              <td>{value}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </>
  ) : (
    <>
      <div className="file">
        <FileText />
        Field report.txt<span>v{w.revised ? 2 : 1}</span>
      </div>
      <div className="lines">
        {brief(w.revised).map((t, index) => (
          <p key={t} className={index && w.revised ? "changed" : ""}>
            {t}
          </p>
        ))}
      </div>
    </>
  );
  function demoChange() {
    if (survey) {
      setDraft(String(w.count === 40 ? 38 : 40));
      open("counts");
    } else
      save(
        { revised: true },
        "Found two changes in the brief. Your task and date are unchanged.",
      );
  }
  function switchTo(mode: Work["mode"]) {
    setSession({ ...session, work: { ...w, mode } });
    say("");
  }
  return (
    <>
      <header className="top">
        <div className="width">
          <div className="brand">
            <img src="/demo/icon.svg" alt="" width="33" height="33" />
            Carry
          </div>
          <span className="tag">Interactive demo</span>
          <div className="right">
            <button
              className="quiet"
              onClick={() => open("reset")}
              title="Reset demo"
              aria-label="Reset demo"
            >
              <RotateCcw />
              <span>Reset</span>
            </button>
            <button className="watch" onClick={() => open("film")}>
              <Play fill="currentColor" />
              Watch demo <small>2:36</small>
            </button>
          </div>
        </div>
      </header>
      <main className="width">
        <div className="scene">
          <div className="intro">
            <span className="eyebrow">
              <BookOpen /> Sample notebook
            </span>
            <h1>Riverside fieldwork</h1>
            <p>When a source changes, you decide what follows.</p>
          </div>
        </div>
        <div className="toolbar">
          <nav aria-label="Notebook">
            <button aria-pressed={survey} onClick={() => switchTo("survey")}>
              <NotebookPen />
              Methods
            </button>
            <button aria-pressed={!survey} onClick={() => switchTo("brief")}>
              <CalendarDays />
              Assignment
            </button>
          </nav>
          <div className="tools">
            <button
              className="quiet"
              aria-label="Undo last change"
              title="Undo last change"
              disabled={!previous.length}
              onClick={undo}
            >
              <Undo2 />
            </button>
            <button
              className="quiet"
              aria-label="Activity"
              title="Activity"
              onClick={() => open("activity")}
            >
              <History />
              <span>Activity</span>
            </button>
            <button
              className="quiet"
              aria-label="Continue on another device"
              title="Continue on another device"
              onClick={() => open("transfer")}
            >
              <Laptop />
              <span>Continue elsewhere</span>
            </button>
          </div>
        </div>
        <div className="work">
          <article className="sheet">
            <div className="row">
              <span className="eyebrow">
                {survey
                  ? "§ 3.2    /    Research draft"
                  : "§ 4.1    /    Study plan"}
              </span>
              <span className={pending ? "attention" : "good"}>
                {pending ? (
                  "Review needed"
                ) : (
                  <>
                    <Check />
                    Up to date
                  </>
                )}
              </span>
            </div>
            <h2>{survey ? "Survey methods" : "Water quality report"}</h2>
            {survey ? (
              <>
                <p className="prose">
                  We asked people along the river how often they used the
                  footpath. After excluding incomplete forms, we analysed{" "}
                  <button className="cite" onClick={() => open("source")}>
                    {before.value}{" "}
                    {w.cited === 1 ? "usable response" : "usable responses"}
                    <sup>1</sup>
                  </button>
                  .
                </p>
                <button className="sourceLink" onClick={() => open("source")}>
                  <Link2 />
                  {sourceLabel}
                  <ArrowUpRight />
                </button>
              </>
            ) : (
              <>
                <p className="prose">
                  Compare the two sampling sites and explain the difference in
                  water clarity.
                </p>
                <div className="task">
                  <FileText />
                  {brief(w.labels)[2]}
                </div>
                <div className="task">
                  <CalendarDays />
                  Due {due(w.monday)}
                </div>
              </>
            )}
            <section className="margin">
              <div className="row">
                <h3>
                  <PencilLine />
                  My field note
                </h3>
                <button
                  onClick={() => {
                    setDraft(w.note);
                    open("edit");
                  }}
                >
                  Edit
                </button>
              </div>
              <p>{w.note || "Add a note for your next visit."}</p>
            </section>
          </article>
          <aside>
            <div className="row">
              <h3>Linked source</h3>
              {survey && <button onClick={demoChange}>Edit count</button>}
            </div>
            {source}
            <section
              className={"review" + (pending ? " pending" : "")}
              aria-live="polite"
            >
              {survey && changed ? (
                <>
                  <h3>One sentence needs a look</h3>
                  <p>
                    The table changed from <del>{before.value}</del> to{" "}
                    <strong>{now.value}</strong>. Your field note stays as you
                    wrote it.
                  </p>
                  <button
                    className="primary"
                    onClick={() =>
                      save(
                        { cited: w.count },
                        "Updated the cited sentence to " +
                          w.count +
                          " usable responses.",
                      )
                    }
                  >
                    Update sentence to {now.value}
                    <ArrowRight />
                  </button>
                </>
              ) : survey ? (
                <>
                  <p>
                    {w.cited === 40
                      ? "Try changing the table. See which sentence Carry flags."
                      : "Your draft matches the source. Try the new assignment deadline next."}
                  </p>
                  {w.cited === 40 ? (
                    <button
                      className="primary"
                      onClick={() =>
                        save(
                          { count: 38 },
                          "Changed the source from 40 to 38 usable responses.",
                        )
                      }
                    >
                      Change 40 to 38 <ArrowRight />
                    </button>
                  ) : (
                    <button
                      className="primary"
                      onClick={() => switchTo("brief")}
                    >
                      Open assignment
                      <ArrowRight />
                    </button>
                  )}
                </>
              ) : !w.revised ? (
                <>
                  <p>
                    The instructor has updated the brief. Compare it with your
                    saved task.
                  </p>
                  <button className="primary" onClick={demoChange}>
                    Check revised brief
                    <ArrowRight />
                  </button>
                </>
              ) : pending ? (
                <>
                  <h3>
                    {!w.labels && !w.monday ? "Two changes" : "One change left"}
                  </h3>
                  {!w.labels && (
                    <button
                      className="apply"
                      onClick={() =>
                        save(
                          { labels: true },
                          "Added the time requirement. Kept your saved deadline.",
                        )
                      }
                    >
                      Add collection time to task
                      <ChevronRight />
                    </button>
                  )}
                  {!w.monday && (
                    <button
                      className="apply"
                      onClick={() =>
                        save(
                          { monday: true },
                          "Moved the deadline to " + due(true) + ".",
                        )
                      }
                    >
                      Move deadline to {due(true)}
                      <ChevronRight />
                    </button>
                  )}
                </>
              ) : (
                <>
                  <h3>
                    <Check />
                    Both changes saved
                  </h3>
                  <p>Open a copy of this notebook on another device.</p>
                  <button className="primary" onClick={() => open("transfer")}>
                    Continue elsewhere
                    <ArrowRight />
                  </button>
                </>
              )}
            </section>
          </aside>
        </div>
        <footer>
          <span>
            {memoryOnly
              ? "Memory only. Refreshing clears your edits."
              : "Sample notebook · Saved in this tab"}
          </span>
          <span role="status">{status}</span>
        </footer>
      </main>
      {panel === "film" && (
        <Dialog title="Carry in action" close={close} film />
      )}
      {panel === "source" && (
        <Dialog title="Why this passage?" close={close}>
          {source}
          <p>
            The highlighted number comes from the <b>Usable responses</b> row.
            Carry compares its Count with the saved citation each time the table
            changes.
          </p>
          <p>
            Saved in draft <b>{before.value}</b> · In table <b>{now.value}</b>
          </p>
          <button className="primary" onClick={close}>
            Back to draft
          </button>
        </Dialog>
      )}
      {panel === "edit" && (
        <Dialog title="My field note" close={close}>
          <form
            onSubmit={(e) => {
              e.preventDefault();
              save(
                { note: draft.trim().replace(/[\uD800-\uDFFF]/gu, "�") },
                "Saved your field note.",
              );
            }}
          >
            <label>
              Sample text only
              <textarea
                rows={5}
                maxLength={600}
                value={draft}
                onChange={(e) => setDraft(e.target.value)}
              />
            </label>
            <button className="primary">Save note</button>
          </form>
        </Dialog>
      )}
      {panel === "counts" && (
        <Dialog title="Edit the table" close={close}>
          <form
            onSubmit={(e) => {
              e.preventDefault();
              save(
                { count: Number(draft) },
                "Updated the usable count to " + draft + ".",
              );
            }}
          >
            <label>
              Usable responses out of 46
              <input
                type="number"
                required
                min={1}
                max={46}
                step={1}
                value={draft}
                onChange={(e) => setDraft(e.target.value)}
              />
            </label>
            <p>The rest are counted as incomplete.</p>
            <button className="primary" disabled={Number(draft) === w.count}>
              Save count
            </button>
          </form>
        </Dialog>
      )}
      {panel === "activity" && (
        <Dialog title="Notebook activity" close={close}>
          <p>
            This browser checks the cited cell and reads dates from the brief.
            Watch the demo to see Carry’s Fly Sprite check Box while the apps
            are closed.
          </p>
          {session.events.length ? (
            <ol>
              {session.events.map((e, i) => (
                <li key={i}>{e}</li>
              ))}
            </ol>
          ) : (
            <p>No changes yet. Start with the linked source.</p>
          )}
          <button className="primary" onClick={() => open("film")}>
            <Play />
            Watch demo
          </button>
        </Dialog>
      )}
      {panel === "transfer" && (
        <Dialog title="Continue elsewhere" close={close}>
          <p>
            Open this link in another browser to pick up a copy. Anyone with it
            can read your field note. Later edits stay on each device.
          </p>
          <label>
            Notebook link
            <input readOnly value={url} onFocus={(e) => e.target.select()} />
          </label>
          <button
            className="primary"
            onClick={async () => {
              try {
                await navigator.clipboard.writeText(url);
                copy("Copied");
              } catch {
                copy("Select the link above and copy it.");
              }
            }}
          >
            <Link2 />
            {copied === "Copied" ? "Link copied" : "Copy link"}
          </button>
          <p role="status">{copied}</p>
        </Dialog>
      )}
      {panel === "load" && (
        <Dialog title="Open notebook copy?" close={close}>
          {incoming ? (
            <>
              <p>
                This replaces the sample in this tab. Only open a copy you
                recognise.
              </p>
              <button className="primary" onClick={() => clear(incoming)}>
                Open copy
              </button>
            </>
          ) : (
            <p>This link is incomplete. Ask for a new copy.</p>
          )}
        </Dialog>
      )}
      {panel === "reset" && (
        <Dialog title="Reset this demo?" close={close}>
          <p>
            Restore the original notebook and clear the changes in this tab.
          </p>
          <div className="buttons">
            <button onClick={close}>Cancel</button>
            <button className="primary" onClick={() => clear()}>
              Reset notebook
            </button>
          </div>
        </Dialog>
      )}
    </>
  );
}
createRoot(document.getElementById("root")!).render(<App />);
