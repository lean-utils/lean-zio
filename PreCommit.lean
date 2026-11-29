import Files

def main (args : List String) : IO UInt32 := LeanFiles.hookMain Files.rule args
