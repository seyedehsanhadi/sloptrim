"""LaTeX tables and reference keys are not prose, and hits say which line they are on."""
import importlib.util
from pathlib import Path

SPEC = importlib.util.spec_from_file_location(
    "sloptrim_latex_detect", Path(__file__).resolve().parents[1] / "scripts/detect.py")
detect = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(detect)

TABLE = r"""\section{Results}
The storage was charged at night in both halls. \autoref{tab:peaks} lists the highest load of each week.

\begin{table}
  \caption{Weekly peaks}
  \label{tab:peaks}
  \begin{tabular}{lrl}
    Hall & Peak & Note \\
    North. & 12 kW & We delve into it later. \\
    South. & 14 kW & Pivotal week. \\
    East. & 11 kW & Holiday. \\
  \end{tabular}
\end{table}

The peaks fell once the storage was large enough to cover the first shift.
"""


def vocab(text, syntax="latex"):
    return detect.scan(text, syntax).get("1_ai_vocabulary", {}).get("count", 0)


def test_table_cells_are_not_sentences_or_hits():
    result = detect.scan(TABLE, "latex")
    assert result["_metrics"]["sentences"] == 3
    assert "1_ai_vocabulary" not in result


def test_every_table_environment_is_skipped():
    for env in ("tabular", "tabular*", "tabularx", "tabulary", "longtable"):
        text = "\\begin{%s}{ll}\nWe delve & into it. \\\\\n\\end{%s}\nPlain text.\n" % (env, env)
        assert vocab(text) == 0, env


def test_nested_table_does_not_end_the_outer_one():
    text = ("\\begin{tabular}{ll}\n\\begin{tabular}[c]{@{}l@{}}Two\\\\ lines\\end{tabular} & x \\\\\n"
            "We delve & into it. \\\\\n\\end{tabular}\nPlain text.\n")
    assert vocab(text) == 0


def test_text_around_a_table_is_still_read():
    assert vocab(TABLE.replace("Weekly peaks", "We delve into the peaks")) == 1
    assert vocab(TABLE.replace("{Results}", "{We delve into results}")) == 1
    assert vocab(TABLE + "\nWe delve into it.\n") == 1


def test_unclosed_table_hides_only_its_own_command():
    assert vocab("\\begin{tabular}{l}\nPlain.\n\nWe delve into it.\n") == 1


def test_commented_end_does_not_close_a_table():
    text = "\\begin{tabular}{l}\nx \\\\\n% \\end{tabular}\nWe delve. \\\\\n\\end{tabular}\nPlain.\n"
    assert vocab(text) == 0


def test_reference_keys_are_not_prose():
    for command in ("autoref", "cref", "Cref", "nameref", "vref"):
        assert vocab("See \\%s{sec:delve} for the rest.\n" % command) == 0, command


def test_clean_still_repairs_characters_inside_a_table():
    text = "\\begin{tabular}{l}\nNor\u200bth \\\\\n\\end{tabular}\n"
    assert detect.scan(text, "latex")["_metrics"]["invisible_chars"] == 1
    assert "\u200b" not in detect.clean_text(text, syntax="latex")


def test_markdown_does_not_read_tex_tables_as_tables():
    assert vocab(TABLE, "markdown") == 2


def test_hits_carry_the_line_of_the_source_file():
    text = ("---\ntitle: x\n---\n\n```\ndelve\n```\n\n> We delve into a quote.\n\n"
            "It\u2019s fine.\u200b We delve into it.\n\nWe leverage it.\n")
    hit = detect.scan(text)["1_ai_vocabulary"]
    assert hit["lines"] == [11, 13]
    assert len(hit["lines"]) == len(hit["samples"])


def test_line_numbers_survive_skipped_latex():
    text = "\\begin{document}\n% note\n" + TABLE + "\\begin{verbatim}\nx\ny\n\\end{verbatim}\nWe delve into it.\n"
    line = text.split("\n").index("We delve into it.") + 1
    assert detect.scan(text, "latex")["1_ai_vocabulary"]["lines"] == [line]


def test_line_is_where_the_words_start_not_the_break_before_them():
    text = "First line here.\nAdditionally, we went.\n\nThen it stopped.\nIn conclusion, it was fine.\n"
    source = text.split("\n")
    for key, hit in detect.scan(text).items():
        for line, sample in zip(hit.get("lines", []), hit["samples"] if key != "_metrics" else []):
            assert source[line - 1].strip(), key


def test_bold_samples_show_only_the_bold_that_counts():
    text = "Open **Settings > Privacy** first. " + " ".join("We saw **thing %d** today." % i for i in range(5))
    hit = detect.scan(text)["56_boldface"]
    assert not any("Settings" in s and "thing" not in s for s in hit["samples"])
    assert len(hit["lines"]) == len(hit["samples"])
