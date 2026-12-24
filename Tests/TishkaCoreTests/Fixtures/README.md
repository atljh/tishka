# Test fixtures

Data files for `TishkaCoreTests`, one directory per feature, loaded through `Bundle.module`.

`hooks/reference-golden.jsonl` records the observable behaviour of
[notchling](https://github.com/Souravdey777/notchling) (MIT, © Sourav Dey) on sample inputs: what its hook
mapper returns for each payload. Tishka's mapper is checked against it wherever the two are meant to agree.
