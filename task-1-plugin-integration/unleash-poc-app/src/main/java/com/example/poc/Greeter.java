package com.example.poc;

/**
 * Minimal sample class so the POC has something to compile and package.
 * The release lifecycle is the focus, not the application logic.
 */
public class Greeter {

    public String greet(String name) {
        return "Hello, " + name + "!";
    }

    public static void main(String[] args) {
        Greeter g = new Greeter();
        String who = args.length > 0 ? args[0] : "world";
        System.out.println(g.greet(who));
    }
}
