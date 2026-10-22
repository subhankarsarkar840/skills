---
name: code-readability
description: The maintainer's mandatory readability contract for any code you write or change, in any language — hard rules on naming, statement density, function size, tensor shape comments, return shapes, the researcher's problem-independent class structure for datasets, models, objectives and trainers (with a worked example in examples/fully_dev/), mathematical code that reads like the equations, and the required plain-English comprehension report at the end of a coding task. Use before writing, editing, refactoring, or reviewing code, and before reporting a finished coding task.
allowed-tools: [Read, Grep, Glob]
---

# Code readability contract (mandatory)

The maintainer reads code slowly. Every line is optimized for a first-time
reader. Cleverness and compactness are defects, not skills. When a clearer
version needs 3x more lines, write the 3x version. Fewer lines never beats
clearer lines.

Scope: new and modified code. Trainers and scripts belonging to completed,
documented experiments are historical snapshots — apply requested fixes
surgically, do not refactor them to this standard unasked. PBS, tmux, and sweep
scripts may stay linear and are exempt from the function-length and class
structure requirements only — naming, one-command-per-line, comments, safety,
and no-duplication still apply.

## Before coding

1. Decide whether the request is a variant or a new track.
   - A variant (a new option, loss term, model form or setting of the same
     problem) is added to the existing files, as an argument with a default.
     Make surgical edits that follow the structure and naming pattern of the
     surrounding code, even when that code does not match the reference
     implementation in
     `/home/scai/phd/aiz228171/skills/code-readability/examples/fully_dev/`.
     Do not move, wrap, rename or restructure existing code to satisfy the
     "Structure" rules. The hard rules (descriptive names, nesting depth,
     shape comments, no tricks) still apply to every line you write. If the
     request cannot be done well without restructuring, stop and ask the
     researcher.
   - A new track (a different problem setup, such as a different boundary
     condition or a different dataset, that must keep the old track
     reproducible) gets sibling files (rule S8). Shared files that the old
     track depends on are copied, not edited. The new files follow every rule
     of "Structure — the researcher's preferred design" below. The FD code in
     `/home/scai/phd/aiz228171/skills/code-readability/examples/fully_dev/` is a complete new track built this way: it is the
     sibling of the constant-inlet track, and its `README.md` shows each rule
     in that code. Follow the structure of
     `/home/scai/phd/aiz228171/skills/code-readability/examples/fully_dev/`
     strictly when you build a new track from scratch. A new standalone file
     in an existing repository, such as a diagnostic script, also follows
     that structure.
   - If you cannot tell which one the request is, ask the researcher. Never
     create a new track on your own initiative.
2. State assumptions. If several interpretations exist, present them rather than
   picking silently. If a simpler approach exists, say so, and push back when
   warranted.
3. If something is unclear, stop and explain exactly what is unclear — do not
   guess and do not paper over it.
4. Before starting, present the recommended implementation: **which files will
   be edited, where in each file, how they will be edited, and how the change
   will be verified**. In autonomous mode, state all four and continue rather
   than waiting.

## Simplicity first

Minimize conceptual complexity, not line count. Nothing speculative.

- No features beyond what was asked.
- No abstractions for single-use code.
- No "flexibility" or "configurability" that wasn't requested.
- No error handling for impossible scenarios.

## Hard rules

1. No ternary inside another expression. No nested ternaries. Use if/else blocks.
2. No comprehension with more than one `for` or with an `if/else` inside — write
   an explicit loop. This never means de-vectorizing numerical or tensor
   operations; keep those vectorized, with named intermediates and shape comments.
3. Descriptive names only: `checkpoint`, not `ck`. Single letters only for loop
   indices and standard math symbols (`theta`, `K`, `X_s`), with the meaning and
   shape stated in a comment.
4. Max nesting depth 2 inside a function. Use early returns and guard clauses.
5. One function, one job, normally under 40 lines. Two exceptions exist: the
   flat trainer script, and the one function that writes all the equations of
   an objective (see "Structure", rules S12 and S17).
6. No tricks: no bool-to-numeric coercion, no walrus, no clever chained indexing
   or broadcasting without a shape comment, no hidden mutation of caller-owned
   data. Explicit mutation of stateful objects (models, optimizers, schedulers,
   buffers, accumulators) is fine when the name or docstring makes it clear.
7. Return a small dict, not a positional tuple of 3+ items, and never
   None-as-a-mode-switch. Never use `@dataclass`. The one exception is a
   mechanical helper of rule S15, which returns its named quantities as a tuple.
8. Every non-obvious block gets a one-line plain-English comment. Explanatory
   comments are always welcome.
9. Comment the shape of every tensor you create: `# (M, n, 2)`.

## Structure — the researcher's preferred design

These rules apply to every research code base, whatever the problem: a
physics-informed operator, graph dataset distillation, or anything else. They
were derived from implementations that the researcher rejected and then had
rewritten one file at a time. Where they conflict with a generic rule elsewhere
in this skill, these rules win.

**A worked example is in `examples/fully_dev/`.** That folder holds a complete
physics-informed pipe-flow implementation that follows these rules, and its
`README.md` translates every rule below, by the same number, into that code.
Read it before you write a new dataset, model, objective or trainer. Copy the
structure, never the science.

### Classes

- **S1. One concern, one compact class.** Each concern of the pipeline gets
  its own class in its own file: a dataset class for the data, a model class
  for the network, and a loss class for the loss function. Logging and
  one-time data checks get their own classes too (S13). Every function
  that the class uses is a method of that class. Do not write module-level
  helpers for a class to call, and do not add a method that the class does not
  use.

  ```python
  # Not: a module-level helper that only the dataset calls
  def normalise_features(features, mean, std):
      return (features - mean) / std

  # Write: the helper is a method of the class that uses it
  class ExampleDataset(Dataset):
      def _normalise_features(self, features):
          return (features - self.feature_mean) / self.feature_std  # (N, F)
  ```

- **S2. Ordinary classes and ordinary methods.** Every method takes `self`. Do
  not use `@dataclass`, `@staticmethod` or `@classmethod`, and never refer to
  the class by its own name inside a method. Use plain dicts for grouped values.
- **S3. The constructor does all the set-up, in numbered order.** `__init__`
  stores its arguments, then runs one step after another, each under a
  `# Step N: ...` comment. The module docstring lists the same steps. Each step
  is one private method that sets attributes on `self` and returns nothing, or
  a short inline block. Constructing the object must be enough; the caller never
  calls a set-up method afterwards. The skeleton after S13 shows this.
- **S4. After construction, a class offers a few public methods**, and the
  trainer calls only those. A public loss method returns `(loss, info_dict)`.

  ```python
  def compute_loss(self, model, batch):
      """(loss, loss_info): the weighted total loss, and each term for logging."""
      loss_matching = ...
      loss_regulariser = ...
      loss = self.w_matching * loss_matching + self.w_regulariser * loss_regulariser
      loss_info = {"matching": loss_matching, "regulariser": loss_regulariser}
      return loss, loss_info
  ```

- **S5. Keep call chains as shallow as the logic allows.** Add a level only
  when it has a clear job of its own, such as choosing a method, applying a
  chain rule, or writing the equations. Never add a level only to make a
  function shorter. Write a short step inline instead of in its own function.
- **S6. Settings arrive as constructor arguments.** The trainer and the main
  support classes have no module-level upper-case constants. Each setting is an
  `__init__` keyword argument with its default. Each fixed constant is an
  attribute set in `__init__`, with its symbol and unit in a comment. File-format
  constants of a helper file, such as column names, may stay module constants.

  ```python
  # Not
  KERNEL_WIDTH = 0.5
  GRAVITY = 9.81

  # Write
  class ExampleObjective:
      def __init__(self, kernel_width=0.5, ridge=1e-6):
          self.kernel_width = float(kernel_width)  # sigma of the RBF kernel
          self.ridge = float(ridge)  # lambda of the kernel ridge regression
          self.gravity = 9.81  # g, m/s^2, a fixed constant
  ```

- **S7. Shared constants and shared objects have one home.** Constants that
  several classes need live in one class, and each user builds its own instance
  from the same arguments. An expensive shared object is built once, and the
  same object is passed to every class that needs it.

  ```python
  # Cheap constants: inside the dataset, the model and the objective alike
  self.constants = SharedConstants(norm_stats, pipe_radius=pipe_radius)

  # Expensive object: built once in the trainer, the same object passed to each user
  real_kernel = RealDataKernel(dataset.real_features, kernel_width=args.kernel_width)
  model = ExampleModel(dataset.norm_stats, real_kernel=real_kernel)
  objective = ExampleObjective(dataset.norm_stats, real_kernel=real_kernel)
  ```

- **S8. A new track gets sibling files, and the old track's files stay
  untouched.** Name the new file after its counterpart with a suffix. Name the
  counterpart in the module docstring ("It follows the flow of ..."), and keep
  its order of operations, so that a reader of the old code recognises the new
  code. Inside the new files, keep one copy of each concept.

### The parts of a training pipeline

- **S9. Dataset.** `__init__` performs every data operation in order: load,
  split, normalise, build any derived inputs, and build one dict per sample. The
  dataset decides every sample's role (for example, whether it carries a label
  or a particular loss) and stores that role in the sample dict as a flag.
  `__getitem__` returns the dict, and the trainer wraps the dataset in a
  `DataLoader`.

  ```python
  sample = {
      "features": features,  # (N, F)
      "label": label,  # (N,)
      "use_label_loss": torch.tensor(index in self.labelled_indices),  # decided here, read by the trainer
  }
  ```

- **S10. Model.** `__init__` builds the network parts, plus any fixed transform
  or constraint that the model applies to its output. That transform is one
  class in the model file, created by the model and applied in its forward
  pass. The forward pass runs numbered steps. Parallel network heads are written
  out one by one, not built in a loop.

  ```python
  # Not
  self.heads = nn.ModuleList([Head(width) for _ in range(2)])

  # Write
  self.head_velocity = Head(width)
  self.head_pressure = Head(width)
  self.constraint = OutputConstraint(norm_stats)

  def forward(self, batch):
      # 1. The latent code.
      latent = self.encoder(batch["input"])  # (B, width)
      # 2. One raw output per head.
      raw_velocity = self.head_velocity(latent)  # (B, N, 1)
      raw_pressure = self.head_pressure(latent)  # (B, N, 1)
      raw = torch.cat([raw_velocity, raw_pressure], dim=-1)  # (B, N, 2)
      # 3. The fixed transform.
      return self.constraint.apply(raw, batch)  # (B, N, 2)
  ```

- **S11. Objective.** The loss is one class. `__init__` precomputes everything
  that does not change during training, such as point sets, index sets, kernels
  or operators. The trainer calls only its public loss methods.
- **S12. Trainer.** It is a flat script under `if __name__ == "__main__":`, not
  a `main()` built from context objects. Its numbered banner sections are
  listed in the module docstring. Every run setting is an `argparse` argument
  with its default, and its `help` text gives the unit and the plan section. The
  script reads `args.<name>` and passes it to the constructors. The epoch loop
  adds the losses and reads the sample flags; it decides nothing else.
  Module-level functions are kept only for evaluation, checkpoints, the
  optimiser step and plotting.

  ```python
  parser.add_argument("--kernel-width", type=float, default=0.5,
                      help="Width sigma of the RBF kernel, dimensionless (PLAN.md Section 3.2).")
  ...
  objective = ExampleObjective(kernel_width=args.kernel_width)  # never KERNEL_WIDTH = args.kernel_width
  ```

- **S13. Side jobs live outside the pipeline classes.** A slow one-time check of
  the raw data is its own class, not part of the dataset `__init__`. Logging,
  diagnostics and plotting are their own class or file, not code in the trainer.

The shape of S3, S4, S9 and S12 together:

```python
class ExampleDataset(Dataset):
    def __init__(self, data_directory, seed, n_labelled=10):
        self.data_directory = data_directory
        self.seed = int(seed)
        self.n_labelled = int(n_labelled)
        # Step 1: read the raw files.
        self._load_raw_data()
        # Step 2: split the items into training and test indices.
        self._split_indices()
        # Step 3: compute the normalisation statistics of the training items.
        self._compute_normalization_stats()
        # Step 4: build one sample dict per item, with its role flags.
        self._build_samples()

    def __getitem__(self, index):
        return self.samples[index]


if __name__ == "__main__":
    # 3. Dataset, model and objective
    dataset = ExampleDataset(args.data_directory, args.seed, n_labelled=args.n_labelled)
    model = ExampleModel(dataset.norm_stats, width=args.width).to(device)
    objective = ExampleObjective(dataset.norm_stats, w_matching=args.w_matching)
    # 5. The epoch loop
    for batch in train_loader:
        loss, loss_info = objective.compute_loss(model, batch)
        if bool(batch["use_label_loss"]):
            loss = loss + args.w_label * objective.compute_label_loss(model, batch)
```

### Mathematical code reads like the equations

This holds for any objective written from equations: PDE residuals, kernel
regression, gradient matching, and so on.

- **S14. Write each equation as it is written on paper.** Give every quantity
  one named variable in the paper's notation; a normalised quantity carries a
  marker, such as `t` for tilde. Write each equation as one expression whose
  terms match the paper, and give each equation its own line, even when the
  equations look alike. Never hide terms inside a stacked column
  (`values[:, 0]`), a loop over components, a contraction such as
  `torch.sum(a * b, dim=1)`, a helper that returns part of an equation, or a
  dict lookup. Unpack such values into named variables first.

  ```python
  # Not: a dict lookup, a stacked column and a contraction hide the terms
  r_mom_x = torch.sum(fields["velocity"] * fields["grad_u"][:, 0], dim=1) + ...
  # Write: named derivatives, then u . grad u_x term by term, as on paper
  dux_dx = fields["dux_dx"]  # d u_x / d x
  dux_dy = fields["dux_dy"]  # d u_x / d y
  dux_dz = fields["dux_dz"]  # d u_x / d z
  r_mom_x = ux * dux_dx + uy * dux_dy + uz * dux_dz + (1.0 / self.rho) * dp_dx - self.nu * lap_ux
  # r_mom_y and r_mom_z follow on their own lines
  ```

  A written-out sum is only for a small, fixed set of named components, such
  as x, y and z. A sum over many points, nodes, samples or features stays one
  vectorised `torch.sum` or one matrix product, such as `kernel_rs @ alpha`
  (S17).

- **S15. Helpers are welcome for mechanical steps**, such as a chain rule or a
  change of normalisation. Inside a helper, each line computes one named
  quantity, and the helper returns them as a tuple of named values.

  ```python
  def _zscore_to_physical(self, std_f, dtf_dx, dtf_dy):
      """df_dx, df_dy of f = std_f f~ + mean_f, from the derivatives of f~ in normalised space."""
      df_dx = std_f * self.inverse_std_x * dtf_dx
      df_dy = std_f * self.inverse_std_y * dtf_dy
      return df_dx, df_dy

  dux_dx, dux_dy = self._zscore_to_physical(self.std_ux, dtux_dx, dtux_dy)
  ```

- **S16. The equations exist once.** When a quantity can be computed by several
  methods (for example autograd and a numerical operator), one small dispatcher
  chooses the method, and one shared function writes the equations. Two copies
  of the same equations drift apart.

  ```python
  def _derivatives(self, field, coordinates):
      """dtf_dx, dtf_dy, dtf_dz by the chosen method; both methods return the same three."""
      if self.gradient_method == "numerical":
          return self._derivatives_numerical(field)
      return self._derivatives_autograd(field, coordinates)

  def compute_residuals(self, model, batch):
      ...  # calls self._derivatives, then writes the one copy of the equations
  ```

- **S17.** The one function that writes all the equations may be longer than 40
  lines. "Vectorised" means that each operation acts on the whole tensor of
  points or items. It does not mean packing separate components into one tensor.

  ```python
  r_cont = dux_dx + duy_dy + duz_dz  # Write: (N,), all points at once
  r_cont = velocity_jacobian.diagonal(dim1=1, dim2=2).sum(dim=1)  # Not: components packed together
  ```

### Checks, docstrings and comments

- **S18.** Check an invariant with one plain `assert` and a message. Check an
  option string with one `ValueError` in `__init__`. Do not build layers of
  custom error handling.
- **S19.** The class docstring lists every constructor argument with its shape
  and unit. A method docstring starts with what the method returns, with its
  shape, and cites the plan section it implements. Comments explain current
  intent, invariants, shapes, or non-obvious reasoning. Plain English first,
  experiment IDs after. No speculative comments ("maybe change this
  threshold").

### S20. Write for a beginner-to-intermediate reader

The researcher is not a professional programmer. Use plain `for` loops, plain
`if`/`else` blocks and named intermediate variables. Do not use decorators,
metaclasses, `functools` tricks, lambdas passed as arguments (a simple sort key
is acceptable), generators where a list works, `**kwargs` forwarding, multiple
inheritance or dense comprehensions.

## Surgical changes

Do not change code that the request does not need: no improvements to adjacent
code, comments or formatting. Where old code conflicts with this contract, the
contract applies only to the lines you changed.

## Before finishing

Re-read your own diff against the hard rules and the "Structure" rules, and
rewrite every violation.

## Final chat response

This report is prose, so skill `response-readability` governs how it is written —
including the tired-ADHD-reader target and the plain-Indian-English rule. Provide:

1. the outcome;
2. the code-reading order with file and line links;
3. one plain-English sentence per materially changed function;
4. the execution flow in plain English;
5. important inputs, outputs, and tensor shapes;
6. verification results;
7. anything that was not verified.
