# navigator (tree file browser); on quit the shell goes to its top folder
def --env --wrapped nav [...args] {
  let f = (mktemp --tmpdir)
  try { ^navigator --cwd-file $f ...$args }
  let d = (open --raw $f | decode utf-8)
  rm $f
  if $d != "" and $d != ($env.PWD | path expand) { cd $d }
}
