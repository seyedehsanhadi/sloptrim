"""One stray artifact in clean English prose must not move the score."""
import importlib.util
from pathlib import Path

import pytest

DETECT = Path(__file__).resolve().parents[1] / "scripts" / "detect.py"
_spec = importlib.util.spec_from_file_location("detect_english_fp", DETECT)
detect = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(detect)

ZWSP = "​"
MAX_DELTA = 5

HUMAN = {
    "email": (
        "Hi Dana, thanks for sending the draft over. I read it on the train this morning and "
        "most of it works well. The budget section is the only part I would change: the travel "
        "line looks low given that we now have two conferences, not one. Could you check the "
        "airfare quotes again? If the numbers hold I can sign off by Thursday. Otherwise let's "
        "talk Friday before the board pack goes out. Best, Marcus"),
    "readme": (
        "# notes-sync\n\nSyncs a folder of markdown notes to a server you control. Open the app "
        "and choose **File > Add folder**. Then enter your server address in the **Server** "
        "field and tap **Connect**. Conflicts are kept as two files, with the newer one named "
        "after the device. There is no account system; the server is just a directory over "
        "SSH. Tested on Linux and macOS."),
    "tutorial": (
        "In this tutorial I'll show how to read a CSV file in Python. We start with the "
        "standard csv module because it needs no installation. Open the file, create a reader, "
        "and loop over the rows. Each row is a list of strings, so convert numbers yourself. "
        "Later I'll show the same job with pandas, which is shorter but pulls in a large "
        "dependency. In the next section we handle files with a header row."),
    "paper": (
        "In this paper we study how sleep duration relates to reaction time in shift workers. "
        "We recruited 84 nurses from two hospitals and measured their reaction time before and "
        "after night shifts. The next section describes the sample and the task. Section 3 "
        "gives results and Section 4 discusses limits. We find that each lost hour of sleep "
        "adds about 12 milliseconds, though the effect is smaller for experienced staff."),
    "news": (
        "The city council voted 7 to 2 on Monday night to widen the bike lane on Harbour "
        "Street, ending a debate that began last spring. Opponents said the project would "
        "remove forty parking spaces. Supporters pointed to two crashes on the street last "
        "year. Work is due to start in September and should take about six weeks. The council "
        "set aside 380,000 dollars from the transport budget."),
}


def score(text):
    return detect.scan(text)["_metrics"]["ai_tell_score"]


def _mid_word(text):
    i = int(len(text) * 0.4)
    while not text[i].isalpha():
        i += 1
    j = i
    while text[j].isalpha():
        j += 1
    while text[i - 1].isalpha():
        i -= 1
    return i, j


def _space(text):
    return text.find(" ", len(text) // 2)


def _in_word(ch):
    def make(text):
        i, j = _mid_word(text)
        m = (i + j) // 2
        return text[:m] + ch + text[m:]
    return make


def _after_space(text):
    k = _space(text)
    return text[:k + 1] + ZWSP + text[k + 1:]


def _nbsp(text):
    k = _space(text)
    return text[:k] + " " + text[k + 1:]


def _redaction(text):
    i, j = _mid_word(text)
    return text[:i] + "xxx" + text[j:]


def _bold_one(text):
    i, j = _mid_word(text)
    return text[:i] + "**" + text[i:j] + "**" + text[j:]


def _note(text):
    k = text.find(". ", len(text) // 2)
    return text[:k + 2] + "\n\n**Note:** " + text[k + 2:]


def _bold_ui_labels(text):
    return text + " Press **Save**, then **Close**, then open **Settings**."


PERTURBATIONS = {
    "zwsp": _in_word(ZWSP),
    "feff": _in_word("﻿"),
    "soft_hyphen": _in_word("­"),
    "zwj": _in_word("‍"),
    "zwsp_after_space": _after_space,
    "nbsp": _nbsp,
    "xxx": _redaction,
    "bold_one": _bold_one,
    "note_label": _note,
    "bold_ui_labels": _bold_ui_labels,
}


@pytest.mark.parametrize("perturbation", sorted(PERTURBATIONS))
@pytest.mark.parametrize("name", sorted(HUMAN))
def test_one_artifact_does_not_move_a_human_score(name, perturbation):
    base = HUMAN[name]
    assert score(PERTURBATIONS[perturbation](base)) - score(base) <= MAX_DELTA


def test_human_texts_stay_clean():
    assert max(score(t) for t in HUMAN.values()) <= 25


PAD = (
    "\n\nThe data come from three regional offices and cover the last four quarters. Each "
    "office reports its own totals, which are then checked against the central ledger. "
    "Differences larger than two percent are sent back for review. The review usually takes "
    "a week, and most differences turn out to be timing issues rather than errors. Staff in "
    "the regional offices have asked for a shared calendar of reporting dates, and the "
    "finance group is considering the request."
)


def test_watermark_and_placeholder_still_floor_at_65():
    text = (
        "The" + ZWSP + " quarterly" + ZWSP + " report" + ZWSP + " shows" + ZWSP + " steady "
        "growth across all divisions. Dear [Your Name], thank you for applying to "
        "[Company Name]." + PAD
    )
    assert score(text) >= 65


def test_three_zero_width_characters_alone_still_score():
    text = (
        "The" + ZWSP + " quarterly" + ZWSP + " report" + ZWSP + " shows" + ZWSP + " steady "
        "growth across all divisions. Customer satisfaction improved, and the support team "
        "resolved tickets faster than last quarter." + PAD
    )
    assert score(text) >= 30


BOLD_SPAM = (
    "Here are the key benefits of **cloud computing** for modern teams. **Scalability** lets "
    "you grow on demand, while **cost efficiency** removes upfront hardware spending. "
    "**Security** is handled by experts, and **reliability** comes from redundant systems. "
    "**Collaboration** improves because everyone works from the **same data**. Choosing the "
    "right **provider** is the most important **decision** you will make." + PAD
)

INLINE_HEADERS = (
    "**Performance:** The new framework is significantly faster than its predecessor.\n"
    "**Security:** Built-in protections guard against common vulnerabilities.\n"
    "**Flexibility:** Developers can customize every layer of the stack.\n"
    "**Community:** A vibrant ecosystem provides plugins and support.\n" + PAD
)

META_NARRATION = (
    "In this article, we will explore how small teams ship software. First, we will look at "
    "planning. Then we will turn to testing. Finally, we will cover release habits.\n\n"
    "As we've seen, planning matters. As mentioned earlier, tests catch bugs before users "
    "do. Now that we have covered both, let's turn to releases.\n\n"
    "To recap what we have covered: planning, testing, and releases. In the next section, we "
    "will see how these fit together." + PAD
)


def test_bold_spam_still_scores():
    assert score(BOLD_SPAM) >= 12


def test_inline_header_list_still_scores():
    assert score(INLINE_HEADERS) >= 15


def test_meta_narration_scores():
    assert score(META_NARRATION) >= 12


def test_single_self_reference_in_a_human_text_is_not_flagged():
    result = detect.scan(HUMAN["paper"])
    assert "31_meta_narration" not in result
    assert "31_signposting" not in result
