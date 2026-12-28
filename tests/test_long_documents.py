"""A pattern used once in a long document is chance, not a habit."""
import random
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import detect

TELLS = [
    "Nestled by the river, the mill still stands.",
    "It stands as a testament to local work.",
    "The rule is simple yet effective.",
    "The gate opened early, reflecting the new timetable.",
    "It's worth noting that the bridge was closed.",
    "The shop opened again, paving the way for a market.",
    "Overall, the count was fair.",
]


def plain(words, seed=3):
    rng = random.Random(seed)
    nouns = "clerk farmer ledger barn ferry road engine letter window harbour field cart".split()
    verbs = "moved sold found carried painted counted left kept mended drew".split()
    paragraphs, total = [], 0
    while total < words:
        sentences = []
        for _ in range(rng.randint(2, 7)):
            n = rng.choice([1, 1, 2, 3, 5])
            sentences.append(" and ".join(
                "the %s %s the %s" % (rng.choice(nouns), rng.choice(verbs), rng.choice(nouns))
                for _ in range(n)).capitalize() + ".")
        paragraph = " ".join(sentences)
        paragraphs.append(paragraph)
        total += len(paragraph.split())
    return paragraphs


def mixed(words, repeats):
    paragraphs = plain(words)
    step = max(1, len(paragraphs) // (len(TELLS) * repeats))
    for i in range(len(TELLS) * repeats):
        at = min(i * step, len(paragraphs) - 1)
        paragraphs[at] += "\n\n" + TELLS[i % len(TELLS)]
    return "\n\n".join(paragraphs)


def score(text):
    return detect.scan(text)["_metrics"]["ai_tell_score"]


def test_one_of_each_in_a_long_document_is_not_flagged():
    assert score(mixed(5000, 1)) <= 40


def test_the_same_patterns_as_a_habit_are_flagged():
    assert score(mixed(5000, 6)) > 40


def test_one_of_each_in_a_short_document_is_still_flagged():
    assert score(mixed(600, 1)) > 40


def test_leftover_chatbot_text_counts_at_any_length():
    text = "\n\n".join(plain(5000)) + "\n\nAs an AI language model, I cannot verify this."
    assert score(text) >= 45
