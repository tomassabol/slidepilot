extension Deck {
    static let demo = Deck(
        id: "demo", current: 1,
        slides: [
            Slide(
                number: 1, title: "Events",
                notes:
                    "Each consumer subscribes independently. This decouples producers from consumers. [advance] Reminder to check time."
            ),
            Slide(
                number: 2, title: "Retries",
                notes: "Retries handle temporary errors. Failed events go to a dead letter queue."),
            Slide(number: 3, title: "Questions", notes: ""),
        ])
}
