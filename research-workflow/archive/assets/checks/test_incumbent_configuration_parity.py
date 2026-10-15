"""Template: the registered P1.3 incumbent must preserve the canonical incumbent.

Adapt a copy of this file inside the pilot's canonical GM test directory. Replace every
TODO before running it. Never execute this global asset in place.

This is adapted from the older ablation-to-baseline template: registering the incumbent
through a new launch path is an ablation whose mechanism is "no scientific change." The
registered cell must therefore have the same scientific configuration and produce
bit-identical outputs on one fixed tiny fixture. Keep seed determinism in the existing
``GM/tests/test_determinism.py`` authority; do not duplicate it here.
"""

from collections.abc import Mapping

import torch


def make_fixed_tiny_fixture() -> dict[str, torch.Tensor]:
    """Build the smallest fixture that exercises the incumbent execution path."""
    coordinates = torch.tensor(
        [[[0.0, 0.0], [0.5, 0.0], [1.0, 0.0]]],
        dtype=torch.float64,
    )
    # (1, 3, 2): one graph, three nodes, two coordinates.
    targets = torch.tensor(
        [[[0.0], [0.25], [1.0]]],
        dtype=torch.float64,
    )
    # (1, 3, 1): one scalar target at each node.
    return {
        "coordinates": coordinates,
        "targets": targets,
    }


def load_canonical_incumbent_configuration() -> dict[str, object]:
    """Return only the scientifically operative canonical incumbent settings."""
    raise NotImplementedError("TODO: load the approved canonical incumbent settings")


def load_registered_incumbent_configuration() -> dict[str, object]:
    """Return the registered cell's scientifically operative settings."""
    raise NotImplementedError("TODO: load the incumbent cell from launch_manifest.json")


def run_canonical_incumbent(
    fixture: Mapping[str, torch.Tensor],
) -> dict[str, torch.Tensor]:
    """Run the established incumbent code path on the fixed fixture."""
    raise NotImplementedError("TODO: call the canonical incumbent path")


def run_registered_incumbent(
    fixture: Mapping[str, torch.Tensor],
) -> dict[str, torch.Tensor]:
    """Run the newly registered incumbent code path on the same fixture."""
    raise NotImplementedError("TODO: call the registered incumbent path")


def assert_tensor_outputs_are_identical(
    actual_outputs: Mapping[str, torch.Tensor],
    expected_outputs: Mapping[str, torch.Tensor],
) -> None:
    """Require identical output names, shapes, dtypes, devices, and values."""
    assert actual_outputs.keys() == expected_outputs.keys()

    for output_name in expected_outputs:
        actual_tensor = actual_outputs[output_name]
        expected_tensor = expected_outputs[output_name]

        assert actual_tensor.shape == expected_tensor.shape, output_name
        assert actual_tensor.dtype == expected_tensor.dtype, output_name
        assert actual_tensor.device == expected_tensor.device, output_name
        assert torch.equal(actual_tensor, expected_tensor), output_name


def test_registered_incumbent_configuration_matches_canonical_exactly() -> None:
    """Operational registration must not alter any scientific setting."""
    canonical_configuration = load_canonical_incumbent_configuration()
    registered_configuration = load_registered_incumbent_configuration()

    assert registered_configuration == canonical_configuration


def test_registered_incumbent_matches_canonical_on_tiny_fixture() -> None:
    """The new registration path must preserve incumbent behavior bit for bit."""
    canonical_fixture = make_fixed_tiny_fixture()
    registered_fixture = make_fixed_tiny_fixture()

    torch.manual_seed(0)
    expected_outputs = run_canonical_incumbent(canonical_fixture)

    torch.manual_seed(0)
    actual_outputs = run_registered_incumbent(registered_fixture)

    assert_tensor_outputs_are_identical(actual_outputs, expected_outputs)
