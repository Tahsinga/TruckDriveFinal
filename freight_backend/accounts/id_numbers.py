"""One way of writing Zimbabwean national ID numbers: 58-2007337V67.

People type them as "58 2007337 V 67", "582007337v67" or copy the whole line
from the card ("58-2007337 V 67 CIT M"). All of those become 58-2007337V67.
Anything that isn't shaped like a Zimbabwean ID (a passport, another
country's ID) is only trimmed, never changed.
"""
import re

_ZIM = re.compile(r"^(\d{2})(\d{6,7})([A-Z])(\d{2})(?:CIT|NC|ALIEN|C|M|F|[A-Z])*$")


def tidy_id_number(value):
    text = (value or "").strip()
    flat = re.sub(r"[\s\-/._]", "", text).upper()
    m = _ZIM.match(flat)
    if not m:
        return text
    return f"{m[1]}-{m[2]}{m[3]}{m[4]}"
