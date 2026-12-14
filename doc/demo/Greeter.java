package hall;

/**
 * The skald at the door.
 *
 * <p>One name is answered with one verse, and a guest with no name is
 * greeted with the hall's: the greeting is a {@link Verse}, said once.
 */

public final class Greeter {

    /**
     * Say one verse to a guest.
     *
     * @param name who the verse is for
     * @param hall the hall the verse is said in
     * @return the verse, said once
     * @throws IllegalArgumentException if {@code name} is empty
     */

    public String greet(String name, String hall) {
        if (name.isEmpty()) {
            throw new IllegalArgumentException("a verse needs a name");
        }
        return "Hail, " + name + "! Welcome to " + hall + ".";
    }
}
