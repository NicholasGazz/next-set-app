"""Quick Swift syntax check for machines without a Swift compiler. It finds broken syntax, not type errors.

Run from the repository root: pip install tree-sitter tree-sitter-swift, then python3 scripts/check_swift_syntax.py
The @Model final class lines in DayLog, ExerciseSummary and WorkoutSetIndex are always listed. Ignore those three.
"""
import sys,glob,tree_sitter_swift as t
from tree_sitter import Language,Parser
P=Parser(Language(t.language()))
def errs(n,o):
    if n.type=='ERROR' or n.is_missing:o.append((n.start_point[0]+1,n.type,n.text[:60]))
    for c in n.children:
        if c.has_error or c.is_missing:errs(c,o)
for f in sorted(glob.glob('**/*.swift',recursive=True)):
    o=[];errs(P.parse(open(f,'rb').read()).root_node,o)
    if o:print(f,o[:4])
