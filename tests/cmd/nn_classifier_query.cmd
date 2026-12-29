The trained XOR classifier accepts each binary input pair and rejects invalid
or incomplete pairs before training. The example's ordinary output golden
covers the loss, the truth table and both class scores.

  $ linea build -O3 "$LINEA_ROOT/examples/nn_classifier.lin" -o xor
  $ ./xor 0 0 > result && tail -n 1 result
  XOR(0, 0) = 0
  $ ./xor 0 1 > result && tail -n 1 result
  XOR(0, 1) = 1
  $ ./xor --cpu 1 0 > result && tail -n 1 result
  XOR(1, 0) = 1
  $ ./xor --device cpu 1 0 > result && tail -n 1 result
  XOR(1, 0) = 1
  $ ./xor 1 1 > result && tail -n 1 result
  XOR(1, 1) = 0
  $ ./xor 2 1 > out 2> err
  [64]
  $ test ! -s out && grep -Fq "invalid value '2' for argument 'A'" err
  $ ./xor 0 > out 2> err
  [64]
  $ test ! -s out && grep -Fq 'Supply either zero or two binary inputs.' err
  $ ./xor --cpu --gpu > out 2> err
  [64]
  $ test ! -s out && grep -Fq 'Select either --cpu or --gpu.' err
  $ ./xor --device cpu --gpu > out 2> err
  [64]
  $ test ! -s out && grep -Fq -- '--device conflicts with --cpu and --gpu.' err
  $ ./xor --device invalid > out 2> err
  [64]
  $ test ! -s out && grep -Fq "invalid value 'invalid' for option '--device'" err
  $ ./xor --help > help
  $ grep -q -- '--steps' help && grep -q -- '--gpu' help && grep -q -- '--device' help
