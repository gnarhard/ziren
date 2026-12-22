// Plays the exercise in the hero the way the app does: says the cue, plays
// the piano up and down the keys, and colours each figure as it is sung.
const box = document.getElementById("demo");
if (box && window.AudioContext) {
  const song = JSON.parse(box.dataset.song);
  const button = box.querySelector(".play");
  const status = box.querySelector(".status");
  const dot = box.querySelector(".dot");
  const figures = [...box.querySelectorAll("polygon")];
  const idle = status.textContent;
  const label = button.getAttribute("aria-label");
  let stop = null;

  // On iPhone and iPad, Safari's speech cuts off the page's piano for good, and
  // it can't be heard on silent. There the cue is only written.
  const apple = /iPhone|iPad|iPod/.test(navigator.userAgent) || (/Mac/.test(navigator.platform) && navigator.maxTouchPoints > 1);
  const speech = apple ? null : window.speechSynthesis;

  const say = (text) =>
    new Promise((done) => {
      if (!speech) return setTimeout(done, 1800); // time to read it
      const words = new SpeechSynthesisUtterance(text);
      words.lang = "en-US";
      words.onend = words.onerror = done;
      setTimeout(done, 4000); // a browser with no voice never answers
      speech.speak(words);
    });

  const show = (key) => {
    figures.forEach((f, i) => f.setAttribute("class", i < key ? "sung" : i === key ? "now" : ""));
    if (figures[key]) figures[key].parentNode.append(figures[key]); // its edge goes on top
  };

  const play = async () => {
    // Heard even when an iPhone's ring switch is on silent.
    if (navigator.audioSession) navigator.audioSession.type = "playback";
    const audio = new AudioContext();
    audio.resume();
    let over = false;
    // A call or Siri can pause the sound: carry on after it.
    audio.onstatechange = () => over || audio.state === "running" || audio.resume().catch(() => {});
    let timer, frame;
    stop = () => {
      over = true;
      stop = null;
      clearInterval(timer);
      cancelAnimationFrame(frame);
      if (speech) speech.cancel();
      audio.close();
      box.classList.remove("playing");
      button.setAttribute("aria-label", label);
      status.textContent = idle;
      dot.hidden = true;
      show(-1);
      box.querySelector("svg").append(...figures);
      figures.forEach((f) => f.removeAttribute("class"));
    };
    box.classList.add("playing");
    button.setAttribute("aria-label", "Stop");
    status.textContent = song.cue;
    await say(song.cue);
    if (over) return;

    const beat = 60 / song.tempo;
    const start = audio.currentTime + 0.3;
    const tone = audio.createPeriodicWave(new Float32Array(8), new Float32Array([0, 1, 0.5, 0.28, 0.14, 0.08, 0.04, 0.02]));
    const out = audio.createGain();
    out.gain.value = 0.35;
    out.connect(audio.destination);
    const strike = (n) => {
      const at = start + n.start * beat;
      const end = at + n.beats * beat;
      const voice = audio.createOscillator();
      const level = audio.createGain();
      voice.setPeriodicWave(tone);
      voice.frequency.value = 440 * 2 ** ((n.midi - 69) / 12);
      level.gain.setValueAtTime(0, at);
      level.gain.linearRampToValueAtTime(n.prelude ? 0.45 : 0.9, at + 0.006);
      level.gain.setTargetAtTime(0, at + 0.006, 0.5);
      level.gain.setTargetAtTime(0, end, 0.05);
      voice.connect(level).connect(out);
      voice.start(at);
      voice.stop(end + 0.4);
    };
    let next = 0;
    const queue = () => {
      while (next < song.notes.length && start + song.notes[next].start * beat < audio.currentTime + 1.5) strike(song.notes[next++]);
    };
    queue();
    timer = setInterval(queue, 200);

    let shown = -1;
    const draw = () => {
      const now = (audio.currentTime - start) / beat;
      if (now > song.beats + 0.5) return stop();
      let i = shown;
      while (i + 1 < song.notes.length && song.notes[i + 1].start <= now) i++;
      if (i !== shown) {
        const n = song.notes[i];
        if (shown < 0 || n.key !== song.notes[shown].key) {
          show(n.key);
          status.textContent = `Key of ${song.keys[n.key]}, ${n.key + 1} of ${song.keys.length}`;
        }
        dot.hidden = false;
        dot.style.left = n.x + "%";
        dot.style.top = n.y + "%";
        shown = i;
      }
      frame = requestAnimationFrame(draw);
    };
    draw();
  };

  button.hidden = false;
  button.addEventListener("click", () => (stop ? stop() : play()));
}
