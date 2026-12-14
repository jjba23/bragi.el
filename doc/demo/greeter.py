# The skald at the door.


def greet(name, hall="Valhöll"):
    """Say one verse to *name*, in *hall*.

    A name with no verse of its own is answered with the hall's.

    Args:
        name: who the verse is for.
        hall: where the verse is said.

    Returns:
        The verse, said once.

    Raises:
        ValueError: if *name* names nobody.

    >>> greet("Bragi")
    'Hail, Bragi! Welcome to Valhöll.'
    """
    if not name:
        raise ValueError("a verse needs a name")
    return f"Hail, {name}! Welcome to {hall}."
