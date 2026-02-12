use std::io::{self, Write};
use std::time::{SystemTime, UNIX_EPOCH};

fn generate_secret_number() -> u32 {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(42);

    (nanos % 100) as u32 + 1
}

fn read_guess() -> Option<u32> {
    let mut input = String::new();
    print!("Enter your guess (1-100): ");
    let _ = io::stdout().flush();

    if io::stdin().read_line(&mut input).is_err() {
        return None;
    }

    input.trim().parse::<u32>().ok()
}

fn play_round() {
    let secret = generate_secret_number();
    let mut attempts_left = 7;

    println!("\n=== Number Hunter ===");
    println!("I'm thinking of a number between 1 and 100.");
    println!("You have {attempts_left} attempts.");

    while attempts_left > 0 {
        match read_guess() {
            Some(guess) if (1..=100).contains(&guess) => {
                attempts_left -= 1;
                if guess == secret {
                    println!("You win! The secret number was {secret}.");
                    return;
                } else if guess < secret {
                    println!("Too low.");
                } else {
                    println!("Too high.");
                }
                println!("Attempts left: {attempts_left}");
            }
            Some(_) => println!("Please enter a number between 1 and 100."),
            None => println!("Invalid input. Try again."),
        }
    }

    println!("Game over. The secret number was {secret}.");
}

fn main() {
    println!("Welcome to Number Hunter!");

    loop {
        play_round();
        print!("\nPlay again? (y/n): ");
        let _ = io::stdout().flush();

        let mut answer = String::new();
        if io::stdin().read_line(&mut answer).is_err() {
            break;
        }

        if answer.trim().eq_ignore_ascii_case("y") {
            continue;
        }
        break;
    }

    println!("Thanks for playing!");
}
